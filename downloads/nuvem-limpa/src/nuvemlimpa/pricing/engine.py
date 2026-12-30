from __future__ import annotations

import json
from collections.abc import Iterable
from pathlib import Path
from typing import Any

HORAS_MES = 730


class Pricing:
    def __init__(self, catalogo: dict | None = None):
        if catalogo is None:
            caminho = Path(__file__).with_name("catalogo.json")
            catalogo = json.loads(caminho.read_text(encoding="utf-8"))
        self.catalogo = catalogo
        self.versao = catalogo.get("versao", "?")

    def _regiao(self, regiao: str) -> tuple[dict, str, bool]:
        regioes = self.catalogo["regioes"]
        if regiao in regioes:
            return regioes[regiao], regiao, False
        ref = self.catalogo.get("regiao_referencia_fallback", "us-east-1")
        return regioes[ref], ref, True

    def _premissas(self, regiao: str, usados: dict[str, Any]) -> dict[str, Any]:
        _, ref, fallback = self._regiao(regiao)
        p = dict(usados)
        p["regiao_preco"] = ref
        p["catalogo_versao"] = self.versao
        if fallback:
            p["aviso"] = f"preço de referência {ref}; a região {regiao} pode variar"
        return p

    @staticmethod
    def _gb(gb) -> float:
        try:
            return max(0.0, float(gb))
        except (TypeError, ValueError):
            return 0.0

    def ebs(self, tipo: str, gb: float, regiao: str) -> tuple[float, str, dict]:
        dados, _, _ = self._regiao(regiao)
        gb = self._gb(gb)
        conhecido = tipo in dados["ebs_gb_mes"]
        preco = dados["ebs_gb_mes"].get(tipo, dados["ebs_gb_mes"]["gp3"])
        valor = round(gb * preco, 2)
        nota_tipo = tipo if conhecido else f"{tipo}, sem preço no catálogo: usado gp3 como referência"
        formula = f"{gb:g} GB × US$ {preco}/GB-mês ({nota_tipo}) = US$ {valor}/mês"
        prem = {"gb": gb, "tipo": tipo, "preco_gb_mes_usd": preco}
        if not conhecido:
            prem["aviso_tipo"] = nota_tipo
        return valor, formula, self._premissas(regiao, prem)

    def ebs_gp2_para_gp3(self, gb: float, regiao: str) -> tuple[float, str, dict]:
        dados, _, _ = self._regiao(regiao)
        gb = self._gb(gb)
        p2, p3 = dados["ebs_gb_mes"]["gp2"], dados["ebs_gb_mes"]["gp3"]
        valor = round(gb * (p2 - p3), 2)
        formula = f"{gb:g} GB × (US$ {p2} gp2 − US$ {p3} gp3) = US$ {valor}/mês"
        return valor, formula, self._premissas(
            regiao, {"gb": gb, "preco_gp2_usd": p2, "preco_gp3_usd": p3})

    def eip_ocioso(self, regiao: str) -> tuple[float, str, dict]:
        dados, _, _ = self._regiao(regiao)
        hora = dados["eip_ocioso_hora"]
        valor = round(hora * HORAS_MES, 2)
        formula = f"US$ {hora}/h × {HORAS_MES} h/mês = US$ {valor}/mês"
        return valor, formula, self._premissas(regiao, {"preco_hora_usd": hora, "horas_mes": HORAS_MES})

    def snapshot_ebs(self, gb: float, regiao: str) -> tuple[float, str, dict]:
        dados, _, _ = self._regiao(regiao)
        gb = self._gb(gb)
        preco = dados["snapshot_ebs_gb_mes"]
        valor = round(gb * preco, 2)
        formula = (f"até {gb:g} GB × US$ {preco}/GB-mês = até US$ {valor}/mês "
                   "(snapshot cobra pelo dado incremental: é um teto, não o valor exato)")
        return valor, formula, self._premissas(regiao, {"gb": gb, "preco_gb_mes_usd": preco, "teto": True})

    def snapshot_rds(self, gb: float, regiao: str) -> tuple[float, str, dict]:
        dados, _, _ = self._regiao(regiao)
        gb = self._gb(gb)
        preco = dados["snapshot_rds_gb_mes"]
        valor = round(gb * preco, 2)
        formula = f"até {gb:g} GB × US$ {preco}/GB-mês = até US$ {valor}/mês (teto)"
        return valor, formula, self._premissas(regiao, {"gb": gb, "preco_gb_mes_usd": preco, "teto": True})


def total_sem_dupla_contagem(achados: Iterable[Any]) -> float:
    """Soma o MAIOR valor por chave_economia; achados sem chave somam direto."""
    por_chave: dict[str, float] = {}
    solto = 0.0
    for a in achados:
        if getattr(a, "suprimido", False):
            continue
        valor = a.economia_mensal_usd
        if not valor or valor < 0:
            continue
        if a.chave_economia:
            por_chave[a.chave_economia] = max(por_chave.get(a.chave_economia, 0.0), valor)
        else:
            solto += valor
    return round(solto + sum(por_chave.values()), 2)
