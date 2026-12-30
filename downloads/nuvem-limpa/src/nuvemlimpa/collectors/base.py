"""Coletores somente-leitura com allowlist em runtime.

Três camadas: política IAM mínima (docs/iam-policy.json), esta allowlist
(o wrapper recusa qualquer método fora dela) e o teste AST em
tests/test_somente_leitura.py.
"""
from __future__ import annotations

ALLOWED_CALLS: dict[str, set[str]] = {
    "sts": {"get_caller_identity"},
    "ec2": {"describe_regions", "describe_instances", "describe_volumes",
            "describe_snapshots", "describe_addresses", "describe_security_groups"},
    "rds": {"describe_db_instances", "describe_db_snapshots"},
    "s3": {"list_buckets", "get_bucket_location", "get_bucket_encryption",
           "get_bucket_versioning", "get_bucket_lifecycle_configuration",
           "get_bucket_policy_status", "get_bucket_acl", "get_public_access_block",
           "get_bucket_tagging"},
    "iam": {"list_users", "get_login_profile", "list_mfa_devices",
            "list_access_keys", "get_access_key_last_used"},
}

# Método boto3 -> ação IAM correspondente (teste cruzado política x código).
METODO_PARA_ACAO = {
    ("sts", "get_caller_identity"): "sts:GetCallerIdentity",
    ("ec2", "describe_regions"): "ec2:DescribeRegions",
    ("ec2", "describe_instances"): "ec2:DescribeInstances",
    ("ec2", "describe_volumes"): "ec2:DescribeVolumes",
    ("ec2", "describe_snapshots"): "ec2:DescribeSnapshots",
    ("ec2", "describe_addresses"): "ec2:DescribeAddresses",
    ("ec2", "describe_security_groups"): "ec2:DescribeSecurityGroups",
    ("rds", "describe_db_instances"): "rds:DescribeDBInstances",
    ("rds", "describe_db_snapshots"): "rds:DescribeDBSnapshots",
    ("s3", "list_buckets"): "s3:ListAllMyBuckets",
    ("s3", "get_bucket_location"): "s3:GetBucketLocation",
    ("s3", "get_bucket_encryption"): "s3:GetBucketEncryption",
    ("s3", "get_bucket_versioning"): "s3:GetBucketVersioning",
    ("s3", "get_bucket_lifecycle_configuration"): "s3:GetBucketLifecycleConfiguration",
    ("s3", "get_bucket_policy_status"): "s3:GetBucketPolicyStatus",
    ("s3", "get_bucket_acl"): "s3:GetBucketAcl",
    ("s3", "get_public_access_block"): "s3:GetPublicAccessBlock",
    ("s3", "get_bucket_tagging"): "s3:GetBucketTagging",
    ("iam", "list_users"): "iam:ListUsers",
    ("iam", "get_login_profile"): "iam:GetLoginProfile",
    ("iam", "list_mfa_devices"): "iam:ListMFADevices",
    ("iam", "list_access_keys"): "iam:ListAccessKeys",
    ("iam", "get_access_key_last_used"): "iam:GetAccessKeyLastUsed",
}


class ChamadaNaoPermitida(RuntimeError):
    pass


class SafeClient:
    """Wrapper que só deixa passar métodos da allowlist do serviço.

    __getattribute__ (não __getattr__): nem o cliente cru (_cliente) nem
    qualquer atributo interno são alcançáveis de fora — só os métodos
    da allowlist.
    """

    def __init__(self, cliente, servico: str):
        object.__setattr__(self, "_cliente", cliente)
        object.__setattr__(self, "_servico", servico)

    def __getattribute__(self, nome: str):
        if nome == "__class__":
            return object.__getattribute__(self, nome)
        cliente = object.__getattribute__(self, "_cliente")
        servico = object.__getattribute__(self, "_servico")
        if nome not in ALLOWED_CALLS.get(servico, set()):
            raise ChamadaNaoPermitida(
                f"{servico}.{nome} não está na allowlist somente-leitura do NuvemLimpa")
        return getattr(cliente, nome)


def tags_dict(lista) -> dict:
    return {t.get("Key"): t.get("Value") for t in (lista or []) if t.get("Key")}


def nome_tag(tags: dict, padrao: str) -> str:
    return tags.get("Name") or padrao
