from __future__ import annotations

import json
from datetime import date
from pathlib import Path

from .config import Config
from .models import ScanResult, Snapshot, agora_iso
from .pricing import Pricing
from .rules import RULE_FUNCS
from .scoring import agrupar_recomendacoes, ordenar, pontuar, resumo


def executar(snapshot: Snapshot, cfg: Config, pricing: Pricing | None = None,
             baseline: dict | None = None) -> ScanResult:
    pricing = pricing or Pricing()
    inicio = agora_iso()
    achados = []
    for regra in RULE_FUNCS:
        achados.extend(regra(snapshot, cfg, pricing))
    for a in achados:
        pontuar(a)
        if cfg.cambio_usd_brl and a.economia_mensal_usd:
            a.economia_mensal_brl = round(a.economia_mensal_usd * cfg.cambio_usd_brl, 2)
    # Supressões justificadas (expirada/sem motivo não suprime)
    hoje = date.fromisoformat(snapshot.referencia[:10])
    for a in achados:
        sup = cfg.supressao_valida(a.fingerprint, hoje)
        if sup:
            a.suprimido = True
            a.supressao_motivo = sup.get("motivo")
    achados = ordenar(achados)
    resolvidos: list[dict] = []
    if baseline is not None:
        anteriores = {x["fingerprint"]: x for x in baseline.get("achados", [])}
        # Suprimido continua existindo: não é "resolvido".
        atuais = {a.fingerprint for a in achados}
        for a in achados:
            a.status_diff = "persistente" if a.fingerprint in anteriores else "novo"
        resolvidos = [{"fingerprint": fp, "check_id": x.get("check_id"),
                       "titulo": x.get("titulo"), "status_diff": "resolvido"}
                      for fp, x in anteriores.items() if fp not in atuais]
    return ScanResult(
        snapshot=snapshot, achados=achados,
        recomendacoes=agrupar_recomendacoes(achados),
        resumo=resumo(achados, snapshot.parcial, cfg.cambio_usd_brl, cfg.cambio_data,
                      sem_verificacao=(snapshot.modo == "real" and snapshot.parcial
                                       and snapshot.coletas_ok == 0)),
        inicio=inicio, fim=agora_iso(), resolvidos=resolvidos)


def carregar_baseline(caminho: str) -> dict:
    dados = json.loads(Path(caminho).read_text(encoding="utf-8"))
    achados = dados.get("achados") if isinstance(dados, dict) else None
    if not isinstance(achados, list) or not all(
            isinstance(a, dict) and a.get("fingerprint") for a in achados):
        raise ValueError("baseline inválido: esperado JSON de um scan do NuvemLimpa "
                         "com a lista 'achados' e fingerprints")
    return dados
