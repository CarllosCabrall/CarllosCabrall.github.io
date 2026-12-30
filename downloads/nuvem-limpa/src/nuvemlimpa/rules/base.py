from __future__ import annotations

from collections.abc import Callable
from datetime import UTC, datetime
from typing import Any

from ..config import Config
from ..models import Finding, Snapshot
from ..pricing import Pricing

# Catálogo único: CLI `checks`, docs/checks.md e demo leem daqui.
# pontos_base: >=80 critica, 60-79 alta, 40-59 media, 20-39 baixa, <20 informativa.
CHECKS: dict[str, dict[str, Any]] = {}


def _c(cid, titulo, categoria, servico, base, descricao, falso_positivo, recomendacao):
    CHECKS[cid] = {
        "id": cid, "titulo": titulo, "categoria": categoria, "servico": servico,
        "pontos_base": base, "descricao": descricao,
        "falso_positivo": falso_positivo, "recomendacao": recomendacao,
    }


# ---- Custo ----
_c("CUSTO-EC2-PARADA", "Instância EC2 parada há muito tempo", "custo", "EC2", 45,
   "Instância parada não cobra compute, mas os discos EBS anexados continuam cobrando.",
   "Pode ser reserva intencional (ex.: ambiente que sobe só em campanha).",
   "Revisar instâncias paradas: se não vão voltar, criar snapshot final e encerrar (ação manual).")
_c("CUSTO-EBS-SOLTO", "Volume EBS não anexado a nenhuma instância", "custo", "EC2", 55,
   "Volume disponível (available) cobra por GB-mês sem servir a nada.",
   "Pode estar guardado para reanexar em breve.",
   "Fazer snapshot de segurança e remover volumes soltos sem uso (ação manual).")
_c("CUSTO-EBS-GP2", "Volume gp2 (geração anterior, mais caro que gp3)", "custo", "EC2", 35,
   "gp3 custa cerca de 20% menos que gp2 com desempenho igual ou melhor.",
   "Workload que dependa de IOPS proporcional ao tamanho pode precisar ajustar o gp3.",
   "Migrar volumes gp2 para gp3 (ação manual, sem downtime na maioria dos casos).")
_c("CUSTO-EIP-LIVRE", "IP elástico sem associação", "custo", "EC2", 45,
   "IP público alocado e não associado cobra por hora.",
   "Pode estar reservado para um DNS que vai apontar em breve.",
   "Liberar IPs elásticos sem associação (ação manual).")
_c("CUSTO-SNAPSHOT-ANTIGO", "Snapshot antigo", "custo", "EC2", 35,
   "Snapshot cobra pelo dado guardado; antigo costuma ser esquecido.",
   "Pode ser retenção exigida por política interna/auditoria.",
   "Revisar snapshots antigos e apagar os que não têm mais função (ação manual).")
_c("CUSTO-SNAPSHOT-ORFAO", "Snapshot de volume que não existe mais", "custo", "EC2", 50,
   "O volume de origem sumiu; o snapshot ficou cobrando sozinho.",
   "Pode ser a última cópia de um sistema encerrado, guardada de propósito.",
   "Confirmar se ainda precisa e apagar snapshots órfãos (ação manual).")
_c("CUSTO-RDS-PARADO", "RDS parado ou snapshot manual antigo de RDS", "custo", "RDS", 50,
   "RDS parado volta sozinho em 7 dias e o storage continua cobrando; snapshot manual antigo cobra por GB.",
   "Snapshot pode ser retenção de auditoria.",
   "Revisar RDS parado/snapshots manuais antigos e decidir encerrar ou apagar (ação manual).")
_c("CUSTO-S3-SEM-LIFECYCLE", "Bucket S3 sem regra de ciclo de vida", "custo", "S3", 30,
   "Sem lifecycle, objeto velho fica na classe cara para sempre. Sem número: não dá para estimar sem saber o padrão de acesso.",
   "Bucket pequeno ou com retenção manual pode não precisar.",
   "Criar regra de ciclo de vida (mover para classe mais barata/expirar) nos buckets com dados (ação manual).")

# ---- Segurança ----
_c("SEG-SG-PORTA-SENSIVEL", "Porta sensível aberta para a internet", "seguranca", "EC2", 80,
   "Security group (firewall da instância) aceitando 0.0.0.0/0 em porta de SSH/RDP/banco/cache.",
   "Bastion host intencional, idealmente com origem restrita mesmo assim.",
   "Fechar portas sensíveis para a internet: restringir a origem ao seu IP/VPN (ação manual).")
_c("SEG-SG-TUDO-ABERTO", "Security group aberto em todas as portas", "seguranca", "EC2", 90,
   "Regra com todos os protocolos/portas para 0.0.0.0/0.",
   "Praticamente nunca é intencional fora de laboratório descartável.",
   "Remover a regra que abre tudo e liberar só as portas necessárias (ação manual).")
_c("SEG-SG-HTTP-ABERTO", "Porta web (80/443) aberta para a internet", "seguranca", "EC2", 10,
   "Normal em servidor web; registrado só para inventário.",
   "É o esperado em site/API pública.",
   "Confirmar que é um servidor web público de propósito; se não for, restringir (ação manual).")
_c("SEG-EBS-SEM-CRIPTO", "Volume EBS sem criptografia", "seguranca", "EC2", 65,
   "Disco sem criptografia em repouso.",
   "Dado já criptografado na aplicação pode reduzir o risco, mas não elimina.",
   "Ativar criptografia padrão da conta e migrar volumes sem criptografia (ação manual).")
_c("SEG-SNAPSHOT-SEM-CRIPTO", "Snapshot sem criptografia", "seguranca", "EC2", 50,
   "Cópia do disco sem criptografia em repouso.",
   "Snapshot de dado público/sem sensibilidade.",
   "Apagar ou copiar snapshots sem criptografia para cópias criptografadas (ação manual).")
_c("SEG-RDS-SEM-CRIPTO", "RDS sem criptografia em repouso", "seguranca", "RDS", 65,
   "Banco sem StorageEncrypted.",
   "Ambiente de teste sem dado real.",
   "Planejar migração para instância criptografada via snapshot (ação manual).")
_c("SEG-RDS-PUBLICO", "RDS acessível publicamente", "seguranca", "RDS", 85,
   "Banco com PubliclyAccessible: alcançável pela internet se o SG permitir.",
   "Raro ser intencional; mesmo assim, prefira acesso privado/VPN.",
   "Tornar o RDS privado e acessar via rede interna/VPN (ação manual).")
_c("SEG-RDS-SEM-BACKUP", "RDS sem backup automático suficiente", "seguranca", "RDS", 70,
   "BackupRetentionPeriod 0 (sem backup) ou abaixo do mínimo configurado.",
   "Banco descartável/recriável por script.",
   "Ativar backup automático do RDS com retenção de pelo menos 7 dias (ação manual).")
_c("SEG-S3-PUBLICO", "Bucket S3 público ou sem bloqueio de acesso público", "seguranca", "S3", 85,
   "Policy/ACL pública, ou Block Public Access desligado/incompleto.",
   "Site estático público de propósito (aí o bloqueio pode ficar ligado com policy controlada).",
   "Ligar o Block Public Access e revisar policy/ACL do bucket (ação manual).")
_c("SEG-S3-SEM-CRIPTO", "Bucket S3 sem criptografia padrão", "seguranca", "S3", 45,
   "Sem criptografia padrão configurada no bucket.",
   "Bucket só com arquivos públicos.",
   "Ativar criptografia padrão (SSE-S3 ou KMS) no bucket (ação manual).")
_c("SEG-S3-SEM-VERSIONAMENTO", "Bucket S3 sem versionamento", "seguranca", "S3", 30,
   "Sem versionamento, exclusão/sobrescrita acidental não tem volta fácil.",
   "Bucket de arquivos temporários/regeráveis.",
   "Ativar versionamento nos buckets importantes (ação manual).")
_c("SEG-IAM-SEM-MFA", "Usuário IAM com console e sem MFA", "seguranca", "IAM", 70,
   "Quem entra no console só com senha é alvo fácil de vazamento de senha.",
   "Usuário de serviço sem uso humano deveria nem ter console.",
   "Ativar MFA (autenticador) para usuários com acesso ao console (ação manual).")
_c("SEG-IAM-CHAVE-ANTIGA", "Chave de acesso IAM antiga ou nunca usada", "seguranca", "IAM", 55,
   "Chave ativa antiga ou nunca usada é credencial esquecida esperando vazar.",
   "Chave de sistema legado com rotação planejada.",
   "Rotacionar chaves antigas e desativar as nunca usadas (ação manual).")
_c("SEG-EC2-IMDSV1", "EC2 aceitando IMDSv1", "seguranca", "EC2", 45,
   "IMDSv1 facilita roubo de credencial via SSRF; IMDSv2 exige token.",
   "Software antigo que ainda não fala IMDSv2.",
   "Exigir IMDSv2 (HttpTokens=required) nas instâncias (ação manual).")

# ---- Governança ----
_c("GOV-SEM-TAGS", "Recurso sem tags obrigatórias", "governanca", "EC2", 25,
   "Sem Owner/Environment/CostCenter (configurável) ninguém sabe de quem é nem quanto custa.",
   "Conta pessoal pequena pode usar outro padrão de tags — ajuste no config.",
   "Aplicar as tags obrigatórias nos recursos (ação manual).")
_c("GOV-SEM-PROTECAO-EXCLUSAO", "RDS sem proteção contra exclusão", "governanca", "RDS", 45,
   "DeletionProtection desligada: um clique errado apaga o banco.",
   "Banco de teste descartável.",
   "Ativar proteção contra exclusão no RDS (ação manual).")
_c("GOV-RDS-SEM-MULTIAZ", "RDS sem Multi-AZ", "governanca", "RDS", 15,
   "Sem réplica em outra zona: falha da zona derruba o banco. Custo × disponibilidade é decisão do dono.",
   "Ambiente de teste/homologação costuma não precisar.",
   "Avaliar Multi-AZ para bancos de produção (ação manual).")
_c("GOV-REGIAO-INESPERADA", "Recurso fora das regiões esperadas", "governanca", "EC2", 45,
   "Recurso em região fora da lista do config: pode ser esquecido ou não autorizado.",
   "Expansão legítima ainda não refletida no config.",
   "Confirmar se o recurso na região inesperada é intencional (ação manual).")

RULE_FUNCS: list[Callable[[Snapshot, Config, Pricing], list[Finding]]] = []


def rule(func):
    RULE_FUNCS.append(func)
    return func


def idade_dias(data_iso: str | None, referencia_iso: str) -> int | None:
    if not data_iso:
        return None
    try:
        d = datetime.fromisoformat(str(data_iso).replace("Z", "+00:00"))
        ref = datetime.fromisoformat(str(referencia_iso).replace("Z", "+00:00"))
    except ValueError:
        return None
    if d.tzinfo is None:
        d = d.replace(tzinfo=UTC)
    if ref.tzinfo is None:
        ref = ref.replace(tzinfo=UTC)
    return max(0, (ref - d).days)


def fator_idade(dias: int | None, rotulo: str) -> list[dict]:
    if dias is None:
        return []
    pontos = 15 if dias >= 365 else 10 if dias >= 180 else 5 if dias >= 90 else 0
    return [{"fator": "idade", "pontos": pontos, "motivo": f"{rotulo} há {dias} dias"}] if pontos else []


def achado(check_id: str, recurso_tipo: str, recurso: dict, evidencia: dict,
           base: int | None = None, fatores: list[dict] | None = None,
           economia: float | None = None, confianca: str | None = None,
           formula: str | None = None, premissas: dict | None = None,
           chave: str | None = None, identidade_extra: str = "") -> Finding:
    meta = CHECKS[check_id]
    return Finding(
        check_id=check_id, titulo=meta["titulo"], categoria=meta["categoria"],
        servico=recurso.get("servico", meta["servico"]),
        recurso_tipo=recurso_tipo,
        recurso_id=str(recurso.get("id", "?")),
        recurso_nome=str(recurso.get("nome") or recurso.get("id", "?")),
        regiao=str(recurso.get("regiao", "-")),
        evidencia=evidencia, recomendacao=meta["recomendacao"],
        pontos_base=meta["pontos_base"] if base is None else base,
        fatores=fatores or [],
        economia_mensal_usd=economia, economia_confianca=confianca,
        economia_formula=formula, economia_premissas=premissas,
        chave_economia=chave, identidade_extra=identidade_extra,
    )
