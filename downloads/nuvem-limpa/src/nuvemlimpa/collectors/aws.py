"""Coletores boto3. Import preguiçoso: o modo demo nunca toca no boto3.

Só metadados de configuração — nunca conteúdo de bucket, dado de banco
nem segredo. Erro num serviço/região vira aviso no relatório (scan
parcial), não crash. Erro de permissão numa verificação pontual (ex.:
criptografia de um bucket) NÃO vira "ausente": vira "desconhecido" +
scan parcial, para não gerar falso positivo nem falso negativo calado.
"""
from __future__ import annotations

import re
from datetime import UTC, datetime

from ..models import Snapshot, agora_iso
from .base import SafeClient, nome_tag, tags_dict


def _iso(valor) -> str | None:
    return valor.isoformat() if hasattr(valor, "isoformat") else (str(valor) if valor else None)


def _codigo(exc: Exception) -> str:
    return getattr(exc, "response", {}).get("Error", {}).get("Code", type(exc).__name__)


def _erro(snap: Snapshot, servico: str, regiao: str, exc: Exception) -> None:
    snap.erros.append({"servico": servico, "regiao": regiao,
                       "erro": f"{_codigo(exc)}: não foi possível verificar {servico} em {regiao}"})


def _paginar(func, chave_lista: str, token_resp: str, token_req: str, **kwargs) -> list:
    """Segue a paginação da API com o mesmo método da allowlist.

    Sem isso, conta grande era truncada em silêncio (RDS/IAM paginam
    em 100 por padrão). Primeira chamada sem token; só pede a próxima
    página se a resposta trouxer token.
    """
    itens: list = []
    resp = func(**kwargs)
    while True:
        itens.extend(resp.get(chave_lista, []) or [])
        token = resp.get(token_resp)
        if not token:
            return itens
        resp = func(**{**kwargs, token_req: token})


def _tentar(func, *args, codigos_ausencia=(), **kwargs):
    """(valor, estado): estado ok | ausente | erro.

    'ausente' = a AWS disse que a configuração não existe (ex.:
    NoSuchLifecycleConfiguration) — isso é um fato, não uma falha.
    'erro' = não deu para verificar (permissão etc.): quem chama
    declara scan parcial e marca o campo como desconhecido.
    """
    try:
        return func(*args, **kwargs), "ok"
    except Exception as exc:
        if _codigo(exc) in codigos_ausencia:
            return None, "ausente"
        return None, "erro"


def _parada_desde(instancia: dict) -> str | None:
    """Data de parada a partir do StateTransitionReason, quando houver.

    Formato típico: "User initiated (2026-12-01 10:00:00 GMT)".
    """
    motivo = instancia.get("StateTransitionReason") or ""
    m = re.search(r"\((\d{4}-\d{2}-\d{2})[ T](\d{2}:\d{2}:\d{2})", motivo)
    if not m:
        return None
    try:
        dt = datetime.strptime(f"{m.group(1)} {m.group(2)}", "%Y-%m-%d %H:%M:%S")
    except ValueError:
        return None
    return dt.replace(tzinfo=UTC).isoformat()


def coletar_ec2(cliente, regiao: str, snap: Snapshot) -> None:
    ec2 = SafeClient(cliente, "ec2")
    try:
        for reserva in _paginar(ec2.describe_instances, "Reservations", "NextToken", "NextToken"):
            for i in reserva.get("Instances", []):
                tags = tags_dict(i.get("Tags"))
                snap.recursos.setdefault("ec2_instances", []).append({
                    "id": i["InstanceId"], "nome": nome_tag(tags, i["InstanceId"]),
                    "regiao": regiao, "servico": "EC2",
                    "estado": i.get("State", {}).get("Name"),
                    "tipo": i.get("InstanceType"),
                    "criada_em": _iso(i.get("LaunchTime")),
                    "parada_desde": _parada_desde(i),
                    "volumes": [m["Ebs"]["VolumeId"] for m in i.get("BlockDeviceMappings", [])
                                if m.get("Ebs", {}).get("VolumeId")],
                    "security_groups": [g["GroupId"] for g in i.get("SecurityGroups", [])],
                    "imdsv2_obrigatorio": i.get("MetadataOptions", {}).get("HttpTokens") == "required",
                    "tags": tags,
                })
        snap.coletas_ok += 1
    except Exception as exc:  # falha parcial graciosa
        _erro(snap, "EC2 instâncias", regiao, exc)
    try:
        for v in _paginar(ec2.describe_volumes, "Volumes", "NextToken", "NextToken"):
            tags = tags_dict(v.get("Tags"))
            snap.recursos.setdefault("ebs_volumes", []).append({
                "id": v["VolumeId"], "nome": nome_tag(tags, v["VolumeId"]),
                "regiao": regiao, "servico": "EC2", "estado": v.get("State"),
                "tipo": v.get("VolumeType"), "tamanho_gb": v.get("Size", 0),
                "criptografado": bool(v.get("Encrypted")), "tags": tags,
            })
        snap.coletas_ok += 1
    except Exception as exc:
        _erro(snap, "EC2 volumes", regiao, exc)
    try:
        snapshots = _paginar(ec2.describe_snapshots, "Snapshots", "NextToken", "NextToken",
                             OwnerIds=["self"])
        for s in snapshots:
            tags = tags_dict(s.get("Tags"))
            snap.recursos.setdefault("snapshots", []).append({
                "id": s["SnapshotId"], "nome": nome_tag(tags, s["SnapshotId"]),
                "regiao": regiao, "servico": "EC2", "volume_id": s.get("VolumeId"),
                "tamanho_gb": s.get("VolumeSize", 0), "criado_em": _iso(s.get("StartTime")),
                "criptografado": bool(s.get("Encrypted")), "tags": tags,
            })
        snap.coletas_ok += 1
    except Exception as exc:
        _erro(snap, "EC2 snapshots", regiao, exc)
    try:
        for a in ec2.describe_addresses().get("Addresses", []):
            snap.recursos.setdefault("eips", []).append({
                "id": a.get("AllocationId") or a.get("PublicIp"), "nome": a.get("PublicIp"),
                "regiao": regiao, "servico": "EC2", "ip": a.get("PublicIp"),
                "associado": bool(a.get("AssociationId") or a.get("InstanceId")
                                  or a.get("NetworkInterfaceId")),
                "tags": tags_dict(a.get("Tags")),
            })
        snap.coletas_ok += 1
    except Exception as exc:
        _erro(snap, "EC2 IPs elásticos", regiao, exc)
    try:
        grupos = _paginar(ec2.describe_security_groups, "SecurityGroups",
                          "NextToken", "NextToken")
        for g in grupos:
            regras = []
            for r in g.get("IpPermissions", []):
                origens = [x.get("CidrIp") for x in r.get("IpRanges", [])]
                origens += [x.get("CidrIpv6") for x in r.get("Ipv6Ranges", [])]
                regras.append({"protocolo": str(r.get("IpProtocol")),
                               "de": r.get("FromPort"), "ate": r.get("ToPort"),
                               "origens": [o for o in origens if o]})
            snap.recursos.setdefault("security_groups", []).append({
                "id": g["GroupId"], "nome": g.get("GroupName") or g["GroupId"],
                "regiao": regiao, "servico": "EC2", "regras_entrada": regras,
                "tags": tags_dict(g.get("Tags")),
            })
        snap.coletas_ok += 1
    except Exception as exc:
        _erro(snap, "EC2 security groups", regiao, exc)


def coletar_rds(cliente, regiao: str, snap: Snapshot) -> None:
    rds = SafeClient(cliente, "rds")
    try:
        for db in _paginar(rds.describe_db_instances, "DBInstances", "Marker", "Marker"):
            snap.recursos.setdefault("rds_instances", []).append({
                "id": db["DBInstanceIdentifier"], "nome": db["DBInstanceIdentifier"],
                "regiao": regiao, "servico": "RDS",
                "estado": db.get("DBInstanceStatus"), "motor": db.get("Engine"),
                "storage_gb": db.get("AllocatedStorage"),
                "criptografado": bool(db.get("StorageEncrypted")),
                "publico": bool(db.get("PubliclyAccessible")),
                "backup_retencao_dias": db.get("BackupRetentionPeriod", 0),
                "protecao_exclusao": bool(db.get("DeletionProtection")),
                "multi_az": bool(db.get("MultiAZ")),
                "tags": tags_dict(db.get("TagList")),
            })
        snap.coletas_ok += 1
    except Exception as exc:
        _erro(snap, "RDS instâncias", regiao, exc)
    try:
        snaps = _paginar(rds.describe_db_snapshots, "DBSnapshots", "Marker", "Marker",
                         SnapshotType="manual")
        for s in snaps:
            snap.recursos.setdefault("rds_snapshots", []).append({
                "id": s["DBSnapshotIdentifier"], "nome": s["DBSnapshotIdentifier"],
                "regiao": regiao, "servico": "RDS", "tipo": s.get("SnapshotType"),
                "instancia_id": s.get("DBInstanceIdentifier"),
                "tamanho_gb": s.get("AllocatedStorage", 0),
                "criado_em": _iso(s.get("SnapshotCreateTime")), "tags": {},
            })
        snap.coletas_ok += 1
    except Exception as exc:
        _erro(snap, "RDS snapshots", regiao, exc)


def coletar_s3(cliente, snap: Snapshot) -> None:
    s3 = SafeClient(cliente, "s3")
    try:
        buckets = s3.list_buckets().get("Buckets", [])
        snap.coletas_ok += 1
    except Exception as exc:
        _erro(snap, "S3", "global", exc)
        return
    for b in buckets:
        nome = b["Name"]
        falhas = []

        def verificar(rotulo, func, *args, codigos_ausencia=(), _falhas=falhas, **kwargs):
            valor, estado = _tentar(func, *args, codigos_ausencia=codigos_ausencia, **kwargs)
            if estado == "erro":
                _falhas.append(rotulo)
            return valor, estado

        loc, estado = verificar("região", s3.get_bucket_location, Bucket=nome)
        if estado == "erro":
            regiao = "desconhecida"
        else:
            regiao = (loc or {}).get("LocationConstraint") or "us-east-1"
            if regiao == "EU":  # valor legado da AWS para eu-west-1
                regiao = "eu-west-1"
        cripto, estado = verificar(
            "criptografia", s3.get_bucket_encryption, Bucket=nome,
            codigos_ausencia=("ServerSideEncryptionConfigurationNotFoundError",))
        criptografia = ("configurada" if estado == "ok"
                        else None if estado == "ausente" else "desconhecida")
        vers, estado = verificar("versionamento", s3.get_bucket_versioning, Bucket=nome)
        versionamento = (vers or {}).get("Status") if estado == "ok" else "desconhecido"
        lifecycle_resp, estado = verificar(
            "lifecycle", s3.get_bucket_lifecycle_configuration, Bucket=nome,
            codigos_ausencia=("NoSuchLifecycleConfiguration",))
        lifecycle = (bool((lifecycle_resp or {}).get("Rules")) if estado == "ok"
                     else False if estado == "ausente" else None)
        policy_resp, estado = verificar(
            "policy", s3.get_bucket_policy_status, Bucket=nome,
            codigos_ausencia=("NoSuchBucketPolicy",))
        policy_publica = (bool((policy_resp or {}).get("PolicyStatus", {}).get("IsPublic"))
                          if estado == "ok" else False if estado == "ausente" else None)
        acl_resp, estado = verificar("ACL", s3.get_bucket_acl, Bucket=nome)
        if estado == "ok":
            acl_publica = any(
                g.get("Grantee", {}).get("URI", "").endswith(("AllUsers", "AuthenticatedUsers"))
                for g in (acl_resp or {}).get("Grants", []))
        else:
            acl_publica = None
        pab_resp, estado = verificar(
            "bloqueio de acesso público", s3.get_public_access_block, Bucket=nome,
            codigos_ausencia=("NoSuchPublicAccessBlockConfiguration",))
        if estado == "ok":
            pab = (pab_resp or {}).get("PublicAccessBlockConfiguration", {})
            bloqueio = bool(pab) and all(pab.get(k) for k in (
                "BlockPublicAcls", "IgnorePublicAcls", "BlockPublicPolicy",
                "RestrictPublicBuckets"))
        elif estado == "ausente":
            bloqueio = False
        else:
            bloqueio = None
        tags_resp, estado = verificar(
            "tags", s3.get_bucket_tagging, Bucket=nome,
            codigos_ausencia=("NoSuchTagSet",))
        tags = tags_dict((tags_resp or {}).get("TagSet", [])) if estado == "ok" else {}
        if falhas:
            snap.erros.append({
                "servico": "S3", "regiao": regiao,
                "erro": f"não foi possível verificar {', '.join(falhas)} do bucket {nome}"})
        snap.recursos.setdefault("s3_buckets", []).append({
            "id": nome, "nome": nome, "regiao": regiao, "servico": "S3",
            "criptografia_padrao": criptografia,
            "versionamento": versionamento, "lifecycle": lifecycle,
            "policy_publica": policy_publica, "acl_publica": acl_publica,
            "bloqueio_publico_completo": bloqueio,
            "tamanho_gb": None, "objetos": None,  # não lê conteúdo: tamanho não medido
            "tags": tags,
        })


def coletar_iam(cliente, snap: Snapshot) -> None:
    iam = SafeClient(cliente, "iam")
    try:
        usuarios = _paginar(iam.list_users, "Users", "Marker", "Marker")
        snap.coletas_ok += 1
    except Exception as exc:
        _erro(snap, "IAM", "global", exc)
        return
    for u in usuarios:
        nome = u["UserName"]
        falhas = []
        _, estado = _tentar(iam.get_login_profile, UserName=nome,
                            codigos_ausencia=("NoSuchEntity",))
        tem_console = True if estado == "ok" else False if estado == "ausente" else None
        if estado == "erro":
            falhas.append("console")
        mfa_resp, estado = _tentar(iam.list_mfa_devices, UserName=nome)
        mfa = bool((mfa_resp or {}).get("MFADevices")) if estado == "ok" else None
        if estado == "erro":
            falhas.append("MFA")
        chaves_resp, estado = _tentar(iam.list_access_keys, UserName=nome)
        chaves = None
        if estado == "ok":
            chaves = []
            for k in (chaves_resp or {}).get("AccessKeyMetadata", []):
                ultimo_resp, estado_uso = _tentar(
                    iam.get_access_key_last_used, AccessKeyId=k["AccessKeyId"])
                ultimo = ((ultimo_resp or {}).get("AccessKeyLastUsed", {})
                          .get("LastUsedDate") if estado_uso == "ok" else None)
                chaves.append({"id": k["AccessKeyId"], "estado": k.get("Status"),
                               "criada_em": _iso(k.get("CreateDate")),
                               "ultimo_uso": _iso(ultimo),
                               "ultimo_uso_desconhecido": estado_uso == "erro"})
        else:
            falhas.append("chaves de acesso")
        if falhas:
            snap.erros.append({
                "servico": "IAM", "regiao": "global",
                "erro": f"não foi possível verificar {', '.join(falhas)} do usuário {nome}"})
        snap.recursos.setdefault("iam_users", []).append({
            "id": nome, "nome": nome, "regiao": "global", "servico": "IAM",
            "tem_console": tem_console, "mfa": mfa, "chaves": chaves, "tags": {},
        })


def coletar_aws(profile: str | None, regioes: list[str], todas_regioes: bool,
                incluir_conta: bool = False) -> Snapshot:
    import boto3  # preguiçoso de propósito
    from botocore.config import Config as BotoConfig

    boto_cfg = BotoConfig(retries={"mode": "adaptive", "max_attempts": 5})
    sessao = boto3.Session(profile_name=profile) if profile else boto3.Session()
    snap = Snapshot(modo="real", referencia=agora_iso())
    if todas_regioes:
        try:
            ec2 = SafeClient(sessao.client("ec2", region_name="us-east-1", config=boto_cfg), "ec2")
            regioes = [r["RegionName"] for r in ec2.describe_regions().get("Regions", [])]
        except Exception as exc:
            _erro(snap, "EC2 regiões", "global", exc)
            regioes = regioes or ["sa-east-1"]
    snap.regioes = list(regioes)
    for regiao in regioes:
        coletar_ec2(sessao.client("ec2", region_name=regiao, config=boto_cfg), regiao, snap)
        coletar_rds(sessao.client("rds", region_name=regiao, config=boto_cfg), regiao, snap)
    coletar_s3(sessao.client("s3", config=boto_cfg), snap)
    coletar_iam(sessao.client("iam", config=boto_cfg), snap)
    if incluir_conta:
        try:
            sts = SafeClient(sessao.client("sts", config=boto_cfg), "sts")
            snap.conta_id = sts.get_caller_identity().get("Account")
        except Exception as exc:
            _erro(snap, "STS", "global", exc)
    return snap
