from __future__ import annotations

from ..config import Config
from ..models import Finding, Snapshot
from ..pricing import Pricing
from .base import achado, fator_idade, idade_dias, rule


@rule
def ec2_parada(snap: Snapshot, cfg: Config, pricing: Pricing) -> list[Finding]:
    out = []
    volumes = {v.get("id"): v for v in snap.lista("ebs_volumes")}
    for inst in snap.lista("ec2_instances"):
        if inst.get("estado") != "stopped":
            continue
        dias = idade_dias(inst.get("parada_desde") or inst.get("criada_em"), snap.referencia)
        if dias is None or dias < cfg.ec2_parada_dias:
            continue
        premissa = "data de parada" if inst.get("parada_desde") else "idade da instância (sem data de parada confiável)"
        residual = 0.0
        for vid in inst.get("volumes", []):
            v = volumes.get(vid)
            if v:
                residual += pricing.ebs(v.get("tipo", "gp3"), v.get("tamanho_gb", 0),
                                        v.get("regiao", inst.get("regiao", "")))[0]
        out.append(achado(
            "CUSTO-EC2-PARADA", "ec2-instance", inst,
            {"estado": "stopped", "parada_ha_dias": dias, "premissa_data": premissa,
             "tipo": inst.get("tipo"), "custo_residual_discos_usd_mes": round(residual, 2),
             "nota": "compute parado = US$ 0; discos contam nos achados dos volumes (sem dupla contagem)"},
            fatores=fator_idade(dias, "instância parada"),
        ))
    return out


@rule
def ebs_solto_e_gp2(snap: Snapshot, cfg: Config, pricing: Pricing) -> list[Finding]:
    out = []
    for v in snap.lista("ebs_volumes"):
        gb, regiao = v.get("tamanho_gb", 0), v.get("regiao", "")
        if v.get("estado") == "available":
            valor, formula, prem = pricing.ebs(v.get("tipo", "gp3"), gb, regiao)
            out.append(achado(
                "CUSTO-EBS-SOLTO", "ebs-volume", v,
                {"estado": "available", "tamanho_gb": gb, "tipo": v.get("tipo")},
                economia=valor, confianca="alta", formula=formula, premissas=prem,
                chave=f"ebs:{v.get('id')}"))
        if v.get("tipo") == "gp2":
            valor, formula, prem = pricing.ebs_gp2_para_gp3(gb, regiao)
            out.append(achado(
                "CUSTO-EBS-GP2", "ebs-volume", v,
                {"tipo": "gp2", "tamanho_gb": gb, "estado": v.get("estado")},
                economia=valor, confianca="media", formula=formula, premissas=prem,
                # mesma chave do solto: total conta só o maior (remover > migrar)
                chave=f"ebs:{v.get('id')}"))
    return out


@rule
def eip_livre(snap: Snapshot, cfg: Config, pricing: Pricing) -> list[Finding]:
    out = []
    for e in snap.lista("eips"):
        if e.get("associado"):
            continue
        valor, formula, prem = pricing.eip_ocioso(e.get("regiao", ""))
        out.append(achado(
            "CUSTO-EIP-LIVRE", "elastic-ip", e,
            {"ip_publico": e.get("ip"), "associado": False},
            economia=valor, confianca="alta", formula=formula, premissas=prem,
            chave=f"eip:{e.get('id')}"))
    return out


@rule
def snapshots(snap: Snapshot, cfg: Config, pricing: Pricing) -> list[Finding]:
    out = []
    volumes_ids = {v.get("id") for v in snap.lista("ebs_volumes")}
    # Se a coleta de volumes falhou (scan parcial), "órfão" seria chute:
    # nesse caso só o critério de idade vale.
    volumes_ok = not any("volumes" in e.get("servico", "") for e in snap.erros)
    for s in snap.lista("snapshots"):
        dias = idade_dias(s.get("criado_em"), snap.referencia)
        orfao = bool(volumes_ok and s.get("volume_id")
                     and s.get("volume_id") not in volumes_ids)
        antigo = dias is not None and dias >= cfg.snapshot_antigo_dias
        if not orfao and not antigo:
            continue
        # Um achado só por snapshot (órfão vence antigo): economia uma vez.
        check = "CUSTO-SNAPSHOT-ORFAO" if orfao else "CUSTO-SNAPSHOT-ANTIGO"
        valor, formula, prem = pricing.snapshot_ebs(s.get("tamanho_gb", 0), s.get("regiao", ""))
        out.append(achado(
            check, "ebs-snapshot", s,
            {"volume_origem": s.get("volume_id"), "volume_existe": (not orfao) if volumes_ok else "não verificado",
             "idade_dias": dias, "tamanho_gb": s.get("tamanho_gb")},
            fatores=fator_idade(dias, "snapshot"),
            economia=valor, confianca="media", formula=formula, premissas=prem,
            chave=f"snapshot:{s.get('id')}"))
    return out


@rule
def rds_parado(snap: Snapshot, cfg: Config, pricing: Pricing) -> list[Finding]:
    out = []
    for db in snap.lista("rds_instances"):
        if db.get("estado") == "stopped":
            out.append(achado(
                "CUSTO-RDS-PARADO", "rds-instance", db,
                {"estado": "stopped", "storage_gb": db.get("storage_gb"),
                 "nota": "RDS parado volta sozinho em até 7 dias e o storage continua cobrando"},
                chave=f"rds:{db.get('id')}"))
    for s in snap.lista("rds_snapshots"):
        dias = idade_dias(s.get("criado_em"), snap.referencia)
        if s.get("tipo") != "manual" or dias is None or dias < cfg.snapshot_antigo_dias:
            continue
        valor, formula, prem = pricing.snapshot_rds(s.get("tamanho_gb", 0), s.get("regiao", ""))
        out.append(achado(
            "CUSTO-RDS-PARADO", "rds-snapshot", s,
            {"tipo_snapshot": "manual", "idade_dias": dias, "tamanho_gb": s.get("tamanho_gb"),
             "instancia_origem": s.get("instancia_id")},
            fatores=fator_idade(dias, "snapshot manual de RDS"),
            economia=valor, confianca="media", formula=formula, premissas=prem,
            chave=f"rds-snapshot:{s.get('id')}"))
    return out


@rule
def s3_sem_lifecycle(snap: Snapshot, cfg: Config, pricing: Pricing) -> list[Finding]:
    out = []
    for b in snap.lista("s3_buckets"):
        if b.get("lifecycle") is not False:
            continue  # True = tem regra; None = não foi possível verificar
        tamanho = b.get("tamanho_gb")
        if tamanho:
            out.append(achado(
                "CUSTO-S3-SEM-LIFECYCLE", "s3-bucket", b,
                {"lifecycle": False, "tamanho_gb": tamanho, "objetos": b.get("objetos")},
                confianca="qualitativa",
                formula="sem estimativa numérica: depende do padrão de acesso aos objetos"))
        else:
            # Scan real não mede tamanho (não lê conteúdo): achado
            # informativo de governança, sem inventar número nem severidade.
            out.append(achado(
                "CUSTO-S3-SEM-LIFECYCLE", "s3-bucket", b,
                {"lifecycle": False, "tamanho_gb": None,
                 "nota": "tamanho não medido (o scanner não lê conteúdo do bucket)"},
                base=15, confianca="qualitativa",
                formula="sem estimativa numérica: depende do padrão de acesso aos objetos"))
    return out
