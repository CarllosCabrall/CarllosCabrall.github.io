from __future__ import annotations

from ..config import Config
from ..models import Finding, Snapshot
from ..pricing import Pricing
from .base import achado, fator_idade, idade_dias, rule

ABERTO = {"0.0.0.0/0", "::/0"}


def _cobre(regra: dict, porta: int) -> bool:
    # Portas sensíveis/web são serviços TCP: regra UDP/ICMP na mesma
    # "porta" (ICMP nem tem porta: é tipo/código) não é o mesmo risco.
    if regra.get("protocolo") in ("-1", "all"):
        return True
    if regra.get("protocolo") not in ("tcp", "6"):
        return False
    de, ate = regra.get("de"), regra.get("ate")
    if not isinstance(de, int) or not isinstance(ate, int):
        return False
    return de <= porta <= ate


def sgs_abertos(snap: Snapshot, cfg: Config | None = None) -> set[str]:
    """SGs com exposição sensível (porta sensível ou tudo aberto).

    Porta web 80/443 aberta é o normal de um servidor web e não conta
    como combinação de risco para o IMDSv1.
    """
    portas = (cfg.portas_sensiveis if cfg else [22, 3389, 5432, 3306, 6379,
                                                27017, 9200, 11211, 1433, 5900])
    ids = set()
    for sg in snap.lista("security_groups"):
        for r in sg.get("regras_entrada", []):
            if not (ABERTO & set(r.get("origens", []))):
                continue
            if r.get("protocolo") in ("-1", "all") or any(_cobre(r, p) for p in portas):
                ids.add(sg.get("id"))
    return ids


@rule
def security_groups(snap: Snapshot, cfg: Config, pricing: Pricing) -> list[Finding]:
    out = []
    for sg in snap.lista("security_groups"):
        tudo_aberto: dict | None = None
        portas_sensiveis: dict[int, set[str]] = {}
        portas_web: dict[int, set[str]] = {}
        for r in sg.get("regras_entrada", []):
            origens = ABERTO & set(r.get("origens", []))
            if not origens:
                continue
            if r.get("protocolo") in ("-1", "all") or (
                    r.get("protocolo") in ("tcp", "6")
                    and r.get("de") == 0 and r.get("ate") == 65535):
                tudo_aberto = {"origens": sorted(origens),
                               "protocolo": r.get("protocolo")}
                continue
            for porta in cfg.portas_sensiveis:
                if _cobre(r, porta):
                    portas_sensiveis.setdefault(porta, set()).update(origens)
            for porta in (80, 443):
                if _cobre(r, porta):
                    portas_web.setdefault(porta, set()).update(origens)
        if tudo_aberto:
            out.append(achado(
                "SEG-SG-TUDO-ABERTO", "security-group", sg,
                {"origem": ", ".join(tudo_aberto["origens"]), "portas": "todas",
                 "protocolo": tudo_aberto["protocolo"]},
                fatores=[{"fator": "exposicao", "pontos": 10,
                          "motivo": "todas as portas abertas para a internet"}]))
            continue  # não triplica com sensível/web: um achado conta a história
        for porta, origens in sorted(portas_sensiveis.items()):
            out.append(achado(
                "SEG-SG-PORTA-SENSIVEL", "security-group", sg,
                {"porta": porta, "origem": ", ".join(sorted(origens))},
                fatores=[{"fator": "exposicao", "pontos": 15,
                          "motivo": f"porta {porta} alcançável de qualquer IP da internet"}]))
        if portas_web and not portas_sensiveis:
            origens_web = sorted(set().union(*portas_web.values()))
            out.append(achado(
                "SEG-SG-HTTP-ABERTO", "security-group", sg,
                {"portas": sorted(portas_web), "origem": ", ".join(origens_web)}))
    return out


@rule
def criptografia(snap: Snapshot, cfg: Config, pricing: Pricing) -> list[Finding]:
    out = []
    for v in snap.lista("ebs_volumes"):
        if not v.get("criptografado"):
            out.append(achado("SEG-EBS-SEM-CRIPTO", "ebs-volume", v,
                              {"criptografado": False, "tamanho_gb": v.get("tamanho_gb"),
                               "estado": v.get("estado")}))
    for s in snap.lista("snapshots"):
        if not s.get("criptografado"):
            out.append(achado("SEG-SNAPSHOT-SEM-CRIPTO", "ebs-snapshot", s,
                              {"criptografado": False, "tamanho_gb": s.get("tamanho_gb")}))
    for db in snap.lista("rds_instances"):
        if not db.get("criptografado"):
            out.append(achado("SEG-RDS-SEM-CRIPTO", "rds-instance", db,
                              {"criptografado": False, "motor": db.get("motor")}))
    for b in snap.lista("s3_buckets"):
        # "desconhecida" = coleta falhou (scan parcial declarado): não chuta.
        if not b.get("criptografia_padrao"):
            out.append(achado("SEG-S3-SEM-CRIPTO", "s3-bucket", b,
                              {"criptografia_padrao": None}))
        if b.get("versionamento") not in ("Enabled", "desconhecido"):
            out.append(achado("SEG-S3-SEM-VERSIONAMENTO", "s3-bucket", b,
                              {"versionamento": b.get("versionamento") or "nunca ativado"}))
    return out


@rule
def rds_exposicao_backup(snap: Snapshot, cfg: Config, pricing: Pricing) -> list[Finding]:
    out = []
    for db in snap.lista("rds_instances"):
        if db.get("publico"):
            out.append(achado(
                "SEG-RDS-PUBLICO", "rds-instance", db,
                {"publicamente_acessivel": True, "motor": db.get("motor")},
                fatores=[{"fator": "exposicao", "pontos": 10,
                          "motivo": "banco alcançável pela internet (se o SG permitir)"}]))
        retencao = db.get("backup_retencao_dias", 0)
        if not isinstance(retencao, (int, float)) or isinstance(retencao, bool):
            continue  # desconhecido: não inventa achado
        if retencao == 0:
            out.append(achado("SEG-RDS-SEM-BACKUP", "rds-instance", db,
                              {"backup_retencao_dias": 0}, base=70))
        elif retencao < cfg.backup_rds_minimo_dias:
            out.append(achado(
                "SEG-RDS-SEM-BACKUP", "rds-instance", db,
                {"backup_retencao_dias": retencao, "minimo_configurado": cfg.backup_rds_minimo_dias},
                base=50))
    return out


@rule
def s3_publico(snap: Snapshot, cfg: Config, pricing: Pricing) -> list[Finding]:
    out = []
    for b in snap.lista("s3_buckets"):
        publico_fato = bool(b.get("policy_publica") or b.get("acl_publica"))
        bloqueio = bool(b.get("bloqueio_publico_completo"))
        desconhecido = any(b.get(k) is None for k in
                           ("policy_publica", "acl_publica", "bloqueio_publico_completo"))
        if desconhecido and not publico_fato:
            continue  # coleta falhou: parcial declarado, sem falso positivo
        if publico_fato and not bloqueio:
            out.append(achado(
                "SEG-S3-PUBLICO", "s3-bucket", b,
                {"policy_publica": bool(b.get("policy_publica")),
                 "acl_publica": bool(b.get("acl_publica")),
                 "bloqueio_acesso_publico": False},
                base=85,
                fatores=[{"fator": "exposicao", "pontos": 15,
                          "motivo": "bucket público de fato, sem bloqueio"}]))
        elif publico_fato and bloqueio:
            out.append(achado(
                "SEG-S3-PUBLICO", "s3-bucket", b,
                {"policy_publica": True, "bloqueio_acesso_publico": True},
                base=70,
                fatores=[{"fator": "mitigacao", "pontos": -15,
                          "motivo": "Block Public Access ligado segura a policy ampla"}]))
        elif not bloqueio:
            out.append(achado(
                "SEG-S3-PUBLICO", "s3-bucket", b,
                {"policy_publica": False, "acl_publica": False,
                 "bloqueio_acesso_publico": False},
                base=65))
    return out


@rule
def iam(snap: Snapshot, cfg: Config, pricing: Pricing) -> list[Finding]:
    out = []
    for u in snap.lista("iam_users"):
        if u.get("tem_console") is True and u.get("mfa") is False:
            out.append(achado("SEG-IAM-SEM-MFA", "iam-user", u,
                              {"tem_console": True, "mfa": False}))
        for chave in u.get("chaves") or []:
            if chave.get("estado") != "Active":
                continue
            idade = idade_dias(chave.get("criada_em"), snap.referencia)
            ultimo = idade_dias(chave.get("ultimo_uso"), snap.referencia)
            nunca = chave.get("ultimo_uso") is None and not chave.get("ultimo_uso_desconhecido")
            if idade is None or idade < cfg.chave_iam_antiga_dias:
                continue
            # Idade acima do limiar dispara mesmo com uso recente: chave
            # velha em uso é justamente a que precisa de rotação.
            base = 65 if idade >= 180 else 50
            out.append(achado(
                "SEG-IAM-CHAVE-ANTIGA", "iam-user", u,
                {"chave_id_final": str(chave.get("id", ""))[-4:], "idade_dias": idade,
                 "ultimo_uso_dias_atras": ultimo, "nunca_usada": nunca},
                base=base, identidade_extra=f"chave:{chave.get('id', '')}",
                fatores=[{**f, "pontos": min(f["pontos"], 10)} for f in fator_idade(idade, "chave ativa")]))
    return out


@rule
def imdsv1(snap: Snapshot, cfg: Config, pricing: Pricing) -> list[Finding]:
    abertos = sgs_abertos(snap, cfg)
    out = []
    for inst in snap.lista("ec2_instances"):
        if inst.get("imdsv2_obrigatorio"):
            continue
        if inst.get("estado") not in ("running", None):
            continue
        fatores = []
        if abertos & set(inst.get("security_groups", [])):
            fatores.append({"fator": "combinacao", "pontos": 15,
                            "motivo": "instância também tem security group aberto para a internet"})
        out.append(achado("SEG-EC2-IMDSV1", "ec2-instance", inst,
                          {"http_tokens": "optional", "estado": inst.get("estado")},
                          fatores=fatores))
    return out
