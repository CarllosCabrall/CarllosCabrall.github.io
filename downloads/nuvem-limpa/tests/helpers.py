from nuvemlimpa.config import Config
from nuvemlimpa.models import Snapshot
from nuvemlimpa.pipeline import executar

REF = "2026-12-30T12:00:00+00:00"
TAGS = {"Owner": "equipe", "Environment": "producao", "CostCenter": "cc-1"}


def snap(recursos, **kw):
    return Snapshot(recursos=recursos, regioes=["sa-east-1"], modo="demo",
                    referencia=REF, **kw)


def rodar(recursos, cfg=None):
    return executar(snap(recursos), cfg or Config())


def ids(resultado):
    return [a.check_id for a in resultado.achados]


def ec2(**kw):
    base = {"id": "i-1", "nome": "srv-1", "regiao": "sa-east-1", "servico": "EC2",
            "estado": "running", "tipo": "t3.micro", "criada_em": "2026-01-01T00:00:00+00:00",
            "parada_desde": None, "volumes": [], "security_groups": [],
            "imdsv2_obrigatorio": True, "tags": dict(TAGS)}
    base.update(kw)
    return base


def volume(**kw):
    base = {"id": "vol-1", "nome": "disco-1", "regiao": "sa-east-1", "servico": "EC2",
            "estado": "in-use", "tipo": "gp3", "tamanho_gb": 50,
            "criptografado": True, "tags": dict(TAGS)}
    base.update(kw)
    return base


def snapshot_ebs(**kw):
    base = {"id": "snap-1", "nome": "snap-1", "regiao": "sa-east-1", "servico": "EC2",
            "volume_id": "vol-1", "tamanho_gb": 50,
            "criado_em": "2026-12-20T00:00:00+00:00", "criptografado": True, "tags": dict(TAGS)}
    base.update(kw)
    return base


def sg(regras, **kw):
    base = {"id": "sg-1", "nome": "sg-1", "regiao": "sa-east-1", "servico": "EC2",
            "regras_entrada": regras, "tags": dict(TAGS)}
    base.update(kw)
    return base


def regra(porta, origem="0.0.0.0/0", protocolo="tcp", ate=None):
    return {"protocolo": protocolo, "de": porta, "ate": porta if ate is None else ate,
            "origens": [origem]}


def rds(**kw):
    base = {"id": "db-1", "nome": "db-1", "regiao": "sa-east-1", "servico": "RDS",
            "estado": "available", "motor": "postgres", "storage_gb": 50,
            "criptografado": True, "publico": False, "backup_retencao_dias": 7,
            "protecao_exclusao": True, "multi_az": True, "tags": dict(TAGS)}
    base.update(kw)
    return base


def bucket(**kw):
    base = {"id": "bucket-1", "nome": "bucket-1", "regiao": "sa-east-1", "servico": "S3",
            "criptografia_padrao": "AES256", "versionamento": "Enabled", "lifecycle": True,
            "policy_publica": False, "acl_publica": False,
            "bloqueio_publico_completo": True, "tamanho_gb": 10, "objetos": 100,
            "tags": dict(TAGS)}
    base.update(kw)
    return base


def usuario(**kw):
    base = {"id": "ana", "nome": "ana", "regiao": "global", "servico": "IAM",
            "tem_console": True, "mfa": True, "chaves": [], "tags": {}}
    base.update(kw)
    return base
