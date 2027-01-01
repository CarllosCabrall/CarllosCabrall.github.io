"""Ingestão + ETL em camadas: bronze (bruto) → prata (limpo) → ouro (KPI).

Extract: payload ``state`` (MQTT ou API, mesmo formato).
Transform: validação de schema e faixa física, deduplicação por
(ativo_id, seq), leitura atrasada aceita e marcada, futura rejeitada,
qualidade do dado registrada como dado.
Load: prata tipada; agregação idempotente por janela para o ouro —
rodar de novo sobre a mesma janela recalcula igual, sem duplicar.
O modelo nunca lê bronze: features saem da prata.
"""
from __future__ import annotations

import math
import statistics
from datetime import datetime, timedelta, timezone

from .dominio import Motor, parse_ts
from .repositorio import Repositorio

FAIXAS = {  # faixa física plausível do estudo
    "vibracaoMmS": (0.0, 50.0),
    "temperaturaC": (-20.0, 200.0),
    "correnteA": (0.0, 500.0),
    "rotacaoRpm": (0.0, 10000.0),
    "horimetroH": (0.0, 1_000_000.0),
}
CAMPOS_OBRIGATORIOS = ("ativoId", "ts", "seq", *FAIXAS.keys())
TOLERANCIA_FUTURO_SEG = 300
ATRASO_SEG = 120


def topico_state(ativo_id: str) -> str:
    return f"motorvigia/ativos/{ativo_id}/state"


def topico_commands(ativo_id: str) -> str:
    return f"motorvigia/ativos/{ativo_id}/commands"


class IngestaoETL:
    def __init__(self, repositorio: Repositorio):
        self.repo = repositorio

    def ingerir(self, payload: dict, topico: str | None = None,
                recebido_em: datetime | None = None) -> dict:
        """Ingere um payload state. Bronze sempre grava o que chegou."""
        if not isinstance(payload, dict):
            raise ValueError("payload de telemetria precisa ser um objeto JSON")
        recebido = recebido_em or datetime.now(timezone.utc)
        ativo_id = payload.get("ativoId") if isinstance(payload.get("ativoId"), str) else None
        bronze_id = self.repo.inserir_bronze(
            ativo_id, topico or (topico_state(ativo_id) if ativo_id else None),
            payload, recebido.isoformat(),
        )
        resultado = {"bronze_id": bronze_id, "ativo_id": ativo_id,
                     "status": "rejeitada", "qualidade": None, "motivos": []}

        faltando = [c for c in CAMPOS_OBRIGATORIOS if c not in payload]
        if faltando:
            resultado["motivos"].append(f"campos ausentes: {', '.join(faltando)}")
            resultado["qualidade"] = "invalida"
            return resultado
        if not ativo_id or self.repo.obter_motor(ativo_id) is None:
            resultado["motivos"].append("ativo desconhecido no cadastro")
            resultado["qualidade"] = "ativo-desconhecido"
            return resultado
        try:
            ts = parse_ts(payload["ts"])
            seq = int(payload["seq"])
            valores = {campo: float(payload[campo]) for campo in FAIXAS}
        except (TypeError, ValueError):
            resultado["motivos"].append("tipo inválido em ts, seq ou sinal numérico")
            resultado["qualidade"] = "invalida"
            return resultado
        if not all(math.isfinite(v) for v in valores.values()):
            resultado["motivos"].append("sinal não finito (NaN/infinito)")
            resultado["qualidade"] = "invalida"
            return resultado
        if (ts - recebido).total_seconds() > TOLERANCIA_FUTURO_SEG:
            resultado["motivos"].append("leitura do futuro além da tolerância")
            resultado["qualidade"] = "futura"
            return resultado

        fora = [c for c, (minimo, maximo) in FAIXAS.items()
                if not minimo <= valores[c] <= maximo]
        if fora:
            qualidade = "fora-de-faixa"
            resultado["motivos"].append(f"fora da faixa física: {', '.join(fora)}")
        elif (recebido - ts).total_seconds() > ATRASO_SEG:
            qualidade = "atrasada"
        else:
            qualidade = "ok"

        inseriu = self.repo.inserir_prata({
            "ativo_id": ativo_id, "seq": seq, "ts": ts.isoformat(),
            "ligado": bool(payload.get("ligado", True)),
            "vibracao_mm_s": valores["vibracaoMmS"],
            "temperatura_c": valores["temperaturaC"],
            "corrente_a": valores["correnteA"],
            "rotacao_rpm": valores["rotacaoRpm"],
            "horimetro_h": valores["horimetroH"],
            "qualidade": qualidade,
        })
        if not inseriu:
            resultado.update(status="duplicada", qualidade="duplicada",
                             motivos=["(ativo_id, seq) já ingerido"])
            return resultado
        resultado.update(status="aceita", qualidade=qualidade, seq=seq, ts=ts.isoformat())
        return resultado

    # --- ouro: agregação por janela -----------------------------------------
    def agregar_janela(self, ativo_id: str, janela_inicio: datetime,
                       janela_segundos: int = 60) -> dict:
        fim = janela_inicio + timedelta(seconds=janela_segundos)
        leituras = self.repo.prata_no_intervalo(
            ativo_id, janela_inicio.isoformat(), fim.isoformat())
        validas = [l for l in leituras if l["qualidade"] in ("ok", "atrasada")]

        def stats(campo):
            valores = [l[campo] for l in validas]
            if not valores:
                return (None, None, None, None)
            return (round(statistics.fmean(valores), 3), min(valores), max(valores),
                    round(statistics.pstdev(valores), 3) if len(valores) > 1 else 0.0)

        vib, temp, corr = stats("vibracao_mm_s"), stats("temperatura_c"), stats("corrente_a")
        avaliacoes = [a for a in self.repo.ultimas_avaliacoes(ativo_id, limite=500)
                      if janela_inicio <= parse_ts(a["ts"]) < fim]
        scores = [a["score"] for a in avaliacoes]
        janela = {
            "ativo_id": ativo_id, "janela_inicio": janela_inicio.isoformat(),
            "janela_segundos": janela_segundos,
            "qtd_leituras": len(leituras), "qtd_validas": len(validas),
            "vibracao_media": vib[0], "vibracao_min": vib[1],
            "vibracao_max": vib[2], "vibracao_desvio": vib[3],
            "temperatura_media": temp[0], "temperatura_min": temp[1],
            "temperatura_max": temp[2], "temperatura_desvio": temp[3],
            "corrente_media": corr[0], "corrente_min": corr[1],
            "corrente_max": corr[2], "corrente_desvio": corr[3],
            "score_medio": round(statistics.fmean(scores), 1) if scores else None,
            "score_max": max(scores) if scores else None,
        }
        self.repo.upsert_ouro(janela)
        return janela

    def agregar_janela_da_leitura(self, ativo_id: str, ts: datetime,
                                  janela_segundos: int = 60) -> dict:
        epoch = int(ts.timestamp())
        inicio = datetime.fromtimestamp(epoch - epoch % janela_segundos, tz=timezone.utc)
        return self.agregar_janela(ativo_id, inicio, janela_segundos)


def _tendencia_por_leitura(valores: list[float]) -> float:
    """Inclinação da regressão linear simples, em unidades por leitura."""
    n = len(valores)
    if n < 2:
        return 0.0
    media_x = (n - 1) / 2.0
    media_y = statistics.fmean(valores)
    denominador = sum((i - media_x) ** 2 for i in range(n))
    if denominador == 0:
        return 0.0
    return sum((i - media_x) * (v - media_y) for i, v in enumerate(valores)) / denominador


def montar_features(leituras: list[dict], motor: Motor) -> dict:
    """Features da janela (prata, ordem cronológica) para o modelo.

    Nível = média ponderada (última leitura pesa mais); tendência por
    leitura captura a rampa de degradação, que é o sinal preditivo.
    """
    if not leituras:
        raise ValueError("sem leituras válidas para montar features")
    recentes = leituras[-12:]

    def nivel(campo):
        valores = [float(l[campo]) for l in recentes]
        return round(0.6 * valores[-1] + 0.4 * statistics.fmean(valores), 4)

    return {
        "vibracao_mm_s": nivel("vibracao_mm_s"),
        "temperatura_c": nivel("temperatura_c"),
        "corrente_relativa": round(nivel("corrente_a") / motor.corrente_nominal_a, 4),
        "vibracao_tendencia": round(
            _tendencia_por_leitura([float(l["vibracao_mm_s"]) for l in recentes]), 4),
        "temperatura_tendencia": round(
            _tendencia_por_leitura([float(l["temperatura_c"]) for l in recentes]), 4),
        "qtd_leituras_janela": len(recentes),
    }
