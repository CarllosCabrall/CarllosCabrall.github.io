"""Modelo de anomalia simples e explicável + monitoramento de drift.

Escolha honesta para o estudo: z-score multivariado sobre o comportamento
normal simulado (baseline), combinado a uma regra de limites físicos.
``risco = max(score_modelo, score_regra)`` — se o modelo falhar, a regra
continua alertando. Cada score vem com os fatores que o explicam, a versão
do modelo é registrada em toda avaliação e o drift compara a distribuição
recente das features com o baseline (PSI + deslocamento em desvios).
Sem histórico real de falha, isto detecta desvio do normal simulado;
não diagnostica máquina de cliente nenhum.
"""
from __future__ import annotations

import math
import statistics

VERSAO_MODELO = "zscore-v1.0.0"
ALGORITMO = "z-score multivariado explicável sobre baseline de operação normal simulada"

# feature -> (média do normal, desvio do normal, peso, rótulo, unidade)
BASELINE_PADRAO: dict[str, dict] = {
    "vibracao_mm_s": {"media": 2.2, "desvio": 0.5, "peso": 0.35, "rotulo": "vibração", "unidade": "mm/s"},
    "temperatura_c": {"media": 62.0, "desvio": 5.0, "peso": 0.25, "rotulo": "temperatura", "unidade": "°C"},
    "corrente_relativa": {"media": 0.82, "desvio": 0.07, "peso": 0.20, "rotulo": "corrente relativa ao nominal", "unidade": "x"},
    "vibracao_tendencia": {"media": 0.0, "desvio": 0.05, "peso": 0.10, "rotulo": "tendência de vibração por leitura", "unidade": "mm/s"},
    "temperatura_tendencia": {"media": 0.0, "desvio": 0.20, "peso": 0.10, "rotulo": "tendência de temperatura por leitura", "unidade": "°C"},
}

# Limites físicos da regra (atenção, crítico) por sinal.
LIMITES = {
    "vibracao_mm_s": (4.5, 7.1),
    "temperatura_c": (80.0, 95.0),
    "corrente_relativa": (1.0, 1.15),
}


def _score_regra(features: dict) -> float:
    """Interpola 0→60→100 conforme o sinal cruza atenção e crítico."""
    pior = 0.0
    for sinal, (atencao, critico) in LIMITES.items():
        valor = features.get(sinal)
        if valor is None:
            continue
        if valor >= critico:
            parcial = 85.0 + min(15.0, (valor - critico) / max(critico, 1e-9) * 50.0)
        elif valor >= atencao:
            parcial = 60.0 + (valor - atencao) / (critico - atencao) * 25.0
        else:
            # Abaixo da atenção a regra só aproxima: curva cúbica, teto 30.
            parcial = max(0.0, valor / atencao) ** 3 * 30.0
        pior = max(pior, parcial)
    return min(100.0, pior)


class ModeloAnomalia:
    def __init__(self, baseline: dict | None = None, versao: str = VERSAO_MODELO):
        self.baseline = baseline or {k: dict(v) for k, v in BASELINE_PADRAO.items()}
        self.versao = versao
        self.algoritmo = ALGORITMO

    def pontuar(self, features: dict) -> dict:
        """Score 0-100, fatores explicáveis e z-scores por feature."""
        zscores: dict[str, float] = {}
        ponderado = 0.0
        peso_total = 0.0
        for nome, ref in self.baseline.items():
            if nome not in features or features[nome] is None:
                continue
            desvio = max(ref["desvio"], 1e-9)
            z = (float(features[nome]) - ref["media"]) / desvio
            zscores[nome] = round(z, 3)
            # Só desvio para cima é risco; abaixo do normal não pontua.
            ponderado += ref["peso"] * max(0.0, z)
            peso_total += ref["peso"]
        z_medio = ponderado / peso_total if peso_total else 0.0
        score_modelo = 100.0 * (1.0 - math.exp(-z_medio / 2.2))
        score = round(max(score_modelo, _score_regra(features)), 1)

        fatores = []
        for nome, z in sorted(zscores.items(), key=lambda item: -item[1]):
            if z < 1.5:
                continue
            ref = self.baseline[nome]
            fatores.append(
                f"{ref['rotulo']} em {features[nome]:.2f} {ref['unidade']}"
                f" (+{z:.1f} desvios do normal simulado)"
            )
        if not fatores:
            fatores.append("sinais dentro do padrão normal simulado")
        return {
            "score": score,
            "score_modelo": round(score_modelo, 1),
            "score_regra": round(_score_regra(features), 1),
            "modelo_versao": self.versao,
            "fatores": fatores,
            "zscores": zscores,
        }

    @classmethod
    def treinar(cls, amostras: list[dict], versao: str) -> "ModeloAnomalia":
        """Recalibra o baseline a partir de janelas de operação normal."""
        if len(amostras) < 5:
            raise ValueError("treino exige ao menos 5 amostras de operação normal")
        baseline = {k: dict(v) for k, v in BASELINE_PADRAO.items()}
        for nome in baseline:
            valores = [float(a[nome]) for a in amostras if a.get(nome) is not None]
            if len(valores) >= 5:
                baseline[nome]["media"] = round(statistics.fmean(valores), 4)
                baseline[nome]["desvio"] = round(max(statistics.pstdev(valores), 0.01), 4)
        return cls(baseline=baseline, versao=versao)

    def drift(self, amostras_recentes: list[dict]) -> dict:
        """Compara features recentes com o baseline: PSI e deslocamento.

        PSI < 0,1 estável; 0,1–0,25 atenção; acima de 0,25, drift —
        "o mundo mudou ou o sensor quebrou": olhar humano antes de retreinar.
        """
        if len(amostras_recentes) < 5:
            return {"status": "dados-insuficientes", "amostras": len(amostras_recentes),
                    "modelo_versao": self.versao, "features": {}}
        detalhes: dict[str, dict] = {}
        psi_max = 0.0
        for nome, ref in self.baseline.items():
            valores = [float(a[nome]) for a in amostras_recentes if a.get(nome) is not None]
            if len(valores) < 5:
                continue
            media, desvio = ref["media"], max(ref["desvio"], 1e-9)
            # Faixas do baseline normal: abaixo de -1σ, -1σ..0, 0..+1σ, acima de +1σ.
            normal = statistics.NormalDist(mu=media, sigma=desvio)
            cortes = [media - desvio, media, media + desvio]
            esperado = [normal.cdf(cortes[0]),
                        normal.cdf(cortes[1]) - normal.cdf(cortes[0]),
                        normal.cdf(cortes[2]) - normal.cdf(cortes[1]),
                        1.0 - normal.cdf(cortes[2])]
            contagens = [0, 0, 0, 0]
            for valor in valores:
                faixa = sum(1 for corte in cortes if valor > corte)
                contagens[faixa] += 1
            psi = 0.0
            for contagem, esp in zip(contagens, esperado):
                obs = max(contagem / len(valores), 0.001)
                esp = max(esp, 0.001)
                psi += (obs - esp) * math.log(obs / esp)
            psi_max = max(psi_max, psi)
            detalhes[nome] = {
                "psi": round(psi, 4),
                "media_recente": round(statistics.fmean(valores), 3),
                "media_baseline": media,
                "deslocamento_desvios": round((statistics.fmean(valores) - media) / desvio, 2),
            }
        status = "drift" if psi_max > 0.25 else "atencao" if psi_max > 0.10 else "estavel"
        return {"status": status, "psi_max": round(psi_max, 4),
                "amostras": len(amostras_recentes), "modelo_versao": self.versao,
                "features": detalhes}
