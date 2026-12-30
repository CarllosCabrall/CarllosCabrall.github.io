from __future__ import annotations

from ..config import Config
from ..models import Finding, Snapshot
from ..pricing import Pricing
from .base import achado, rule

TIPOS_COM_TAGS = [("ec2_instances", "ec2-instance"), ("ebs_volumes", "ebs-volume"),
                  ("rds_instances", "rds-instance"), ("s3_buckets", "s3-bucket")]


@rule
def tags(snap: Snapshot, cfg: Config, pricing: Pricing) -> list[Finding]:
    if not cfg.tags_obrigatorias:
        return []
    out = []
    for chave, tipo in TIPOS_COM_TAGS:
        for r in snap.lista(chave):
            presentes = r.get("tags") if isinstance(r.get("tags"), dict) else {}
            faltando = [t for t in cfg.tags_obrigatorias if not presentes.get(t)]
            if faltando:
                out.append(achado("GOV-SEM-TAGS", tipo, r,
                                  {"tags_faltando": faltando,
                                   "tags_presentes": sorted(presentes)}))
    return out


@rule
def rds_governanca(snap: Snapshot, cfg: Config, pricing: Pricing) -> list[Finding]:
    out = []
    for db in snap.lista("rds_instances"):
        if not db.get("protecao_exclusao"):
            out.append(achado("GOV-SEM-PROTECAO-EXCLUSAO", "rds-instance", db,
                              {"protecao_exclusao": False}))
        if not db.get("multi_az"):
            out.append(achado("GOV-RDS-SEM-MULTIAZ", "rds-instance", db,
                              {"multi_az": False}))
    return out


@rule
def regiao_inesperada(snap: Snapshot, cfg: Config, pricing: Pricing) -> list[Finding]:
    if not cfg.regioes_esperadas:
        return []
    out = []
    for chave, tipo in TIPOS_COM_TAGS + [("snapshots", "ebs-snapshot")]:
        for r in snap.lista(chave):
            regiao = r.get("regiao")
            if regiao and regiao not in cfg.regioes_esperadas:
                out.append(achado(
                    "GOV-REGIAO-INESPERADA", tipo, r,
                    {"regiao": regiao, "regioes_esperadas": cfg.regioes_esperadas}))
    return out
