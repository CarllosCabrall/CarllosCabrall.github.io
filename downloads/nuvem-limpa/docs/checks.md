# Catálogo de checks do NuvemLimpa

Gerado a partir do registro de checks do código (`src/nuvemlimpa/rules/base.py`) —
a mesma fonte do comando `nuvemlimpa checks` e da demo pública. Não edite à mão.

## Custo — recursos parados custando dinheiro

### `CUSTO-EBS-GP2` — Volume gp2 (geração anterior, mais caro que gp3)

- Serviço: EC2 · pontos-base: 35
- gp3 custa cerca de 20% menos que gp2 com desempenho igual ou melhor.
- Pode ser intencional quando: Workload que dependa de IOPS proporcional ao tamanho pode precisar ajustar o gp3.
- Recomendação: Migrar volumes gp2 para gp3 (ação manual, sem downtime na maioria dos casos).

### `CUSTO-EBS-SOLTO` — Volume EBS não anexado a nenhuma instância

- Serviço: EC2 · pontos-base: 55
- Volume disponível (available) cobra por GB-mês sem servir a nada.
- Pode ser intencional quando: Pode estar guardado para reanexar em breve.
- Recomendação: Fazer snapshot de segurança e remover volumes soltos sem uso (ação manual).

### `CUSTO-EC2-PARADA` — Instância EC2 parada há muito tempo

- Serviço: EC2 · pontos-base: 45
- Instância parada não cobra compute, mas os discos EBS anexados continuam cobrando.
- Pode ser intencional quando: Pode ser reserva intencional (ex.: ambiente que sobe só em campanha).
- Recomendação: Revisar instâncias paradas: se não vão voltar, criar snapshot final e encerrar (ação manual).

### `CUSTO-EIP-LIVRE` — IP elástico sem associação

- Serviço: EC2 · pontos-base: 45
- IP público alocado e não associado cobra por hora.
- Pode ser intencional quando: Pode estar reservado para um DNS que vai apontar em breve.
- Recomendação: Liberar IPs elásticos sem associação (ação manual).

### `CUSTO-RDS-PARADO` — RDS parado ou snapshot manual antigo de RDS

- Serviço: RDS · pontos-base: 50
- RDS parado volta sozinho em 7 dias e o storage continua cobrando; snapshot manual antigo cobra por GB.
- Pode ser intencional quando: Snapshot pode ser retenção de auditoria.
- Recomendação: Revisar RDS parado/snapshots manuais antigos e decidir encerrar ou apagar (ação manual).

### `CUSTO-S3-SEM-LIFECYCLE` — Bucket S3 sem regra de ciclo de vida

- Serviço: S3 · pontos-base: 30
- Sem lifecycle, objeto velho fica na classe cara para sempre. Sem número: não dá para estimar sem saber o padrão de acesso.
- Pode ser intencional quando: Bucket pequeno ou com retenção manual pode não precisar.
- Recomendação: Criar regra de ciclo de vida (mover para classe mais barata/expirar) nos buckets com dados (ação manual).

### `CUSTO-SNAPSHOT-ANTIGO` — Snapshot antigo

- Serviço: EC2 · pontos-base: 35
- Snapshot cobra pelo dado guardado; antigo costuma ser esquecido.
- Pode ser intencional quando: Pode ser retenção exigida por política interna/auditoria.
- Recomendação: Revisar snapshots antigos e apagar os que não têm mais função (ação manual).

### `CUSTO-SNAPSHOT-ORFAO` — Snapshot de volume que não existe mais

- Serviço: EC2 · pontos-base: 50
- O volume de origem sumiu; o snapshot ficou cobrando sozinho.
- Pode ser intencional quando: Pode ser a última cópia de um sistema encerrado, guardada de propósito.
- Recomendação: Confirmar se ainda precisa e apagar snapshots órfãos (ação manual).

## Segurança — risco aberto

### `SEG-EBS-SEM-CRIPTO` — Volume EBS sem criptografia

- Serviço: EC2 · pontos-base: 65
- Disco sem criptografia em repouso.
- Pode ser intencional quando: Dado já criptografado na aplicação pode reduzir o risco, mas não elimina.
- Recomendação: Ativar criptografia padrão da conta e migrar volumes sem criptografia (ação manual).

### `SEG-EC2-IMDSV1` — EC2 aceitando IMDSv1

- Serviço: EC2 · pontos-base: 45
- IMDSv1 facilita roubo de credencial via SSRF; IMDSv2 exige token.
- Pode ser intencional quando: Software antigo que ainda não fala IMDSv2.
- Recomendação: Exigir IMDSv2 (HttpTokens=required) nas instâncias (ação manual).

### `SEG-IAM-CHAVE-ANTIGA` — Chave de acesso IAM antiga ou nunca usada

- Serviço: IAM · pontos-base: 55
- Chave ativa antiga ou nunca usada é credencial esquecida esperando vazar.
- Pode ser intencional quando: Chave de sistema legado com rotação planejada.
- Recomendação: Rotacionar chaves antigas e desativar as nunca usadas (ação manual).

### `SEG-IAM-SEM-MFA` — Usuário IAM com console e sem MFA

- Serviço: IAM · pontos-base: 70
- Quem entra no console só com senha é alvo fácil de vazamento de senha.
- Pode ser intencional quando: Usuário de serviço sem uso humano deveria nem ter console.
- Recomendação: Ativar MFA (autenticador) para usuários com acesso ao console (ação manual).

### `SEG-RDS-PUBLICO` — RDS acessível publicamente

- Serviço: RDS · pontos-base: 85
- Banco com PubliclyAccessible: alcançável pela internet se o SG permitir.
- Pode ser intencional quando: Raro ser intencional; mesmo assim, prefira acesso privado/VPN.
- Recomendação: Tornar o RDS privado e acessar via rede interna/VPN (ação manual).

### `SEG-RDS-SEM-BACKUP` — RDS sem backup automático suficiente

- Serviço: RDS · pontos-base: 70
- BackupRetentionPeriod 0 (sem backup) ou abaixo do mínimo configurado.
- Pode ser intencional quando: Banco descartável/recriável por script.
- Recomendação: Ativar backup automático do RDS com retenção de pelo menos 7 dias (ação manual).

### `SEG-RDS-SEM-CRIPTO` — RDS sem criptografia em repouso

- Serviço: RDS · pontos-base: 65
- Banco sem StorageEncrypted.
- Pode ser intencional quando: Ambiente de teste sem dado real.
- Recomendação: Planejar migração para instância criptografada via snapshot (ação manual).

### `SEG-S3-PUBLICO` — Bucket S3 público ou sem bloqueio de acesso público

- Serviço: S3 · pontos-base: 85
- Policy/ACL pública, ou Block Public Access desligado/incompleto.
- Pode ser intencional quando: Site estático público de propósito (aí o bloqueio pode ficar ligado com policy controlada).
- Recomendação: Ligar o Block Public Access e revisar policy/ACL do bucket (ação manual).

### `SEG-S3-SEM-CRIPTO` — Bucket S3 sem criptografia padrão

- Serviço: S3 · pontos-base: 45
- Sem criptografia padrão configurada no bucket.
- Pode ser intencional quando: Bucket só com arquivos públicos.
- Recomendação: Ativar criptografia padrão (SSE-S3 ou KMS) no bucket (ação manual).

### `SEG-S3-SEM-VERSIONAMENTO` — Bucket S3 sem versionamento

- Serviço: S3 · pontos-base: 30
- Sem versionamento, exclusão/sobrescrita acidental não tem volta fácil.
- Pode ser intencional quando: Bucket de arquivos temporários/regeráveis.
- Recomendação: Ativar versionamento nos buckets importantes (ação manual).

### `SEG-SG-HTTP-ABERTO` — Porta web (80/443) aberta para a internet

- Serviço: EC2 · pontos-base: 10
- Normal em servidor web; registrado só para inventário.
- Pode ser intencional quando: É o esperado em site/API pública.
- Recomendação: Confirmar que é um servidor web público de propósito; se não for, restringir (ação manual).

### `SEG-SG-PORTA-SENSIVEL` — Porta sensível aberta para a internet

- Serviço: EC2 · pontos-base: 80
- Security group (firewall da instância) aceitando 0.0.0.0/0 em porta de SSH/RDP/banco/cache.
- Pode ser intencional quando: Bastion host intencional, idealmente com origem restrita mesmo assim.
- Recomendação: Fechar portas sensíveis para a internet: restringir a origem ao seu IP/VPN (ação manual).

### `SEG-SG-TUDO-ABERTO` — Security group aberto em todas as portas

- Serviço: EC2 · pontos-base: 90
- Regra com todos os protocolos/portas para 0.0.0.0/0.
- Pode ser intencional quando: Praticamente nunca é intencional fora de laboratório descartável.
- Recomendação: Remover a regra que abre tudo e liberar só as portas necessárias (ação manual).

### `SEG-SNAPSHOT-SEM-CRIPTO` — Snapshot sem criptografia

- Serviço: EC2 · pontos-base: 50
- Cópia do disco sem criptografia em repouso.
- Pode ser intencional quando: Snapshot de dado público/sem sensibilidade.
- Recomendação: Apagar ou copiar snapshots sem criptografia para cópias criptografadas (ação manual).

## Governança

### `GOV-RDS-SEM-MULTIAZ` — RDS sem Multi-AZ

- Serviço: RDS · pontos-base: 15
- Sem réplica em outra zona: falha da zona derruba o banco. Custo × disponibilidade é decisão do dono.
- Pode ser intencional quando: Ambiente de teste/homologação costuma não precisar.
- Recomendação: Avaliar Multi-AZ para bancos de produção (ação manual).

### `GOV-REGIAO-INESPERADA` — Recurso fora das regiões esperadas

- Serviço: EC2 · pontos-base: 45
- Recurso em região fora da lista do config: pode ser esquecido ou não autorizado.
- Pode ser intencional quando: Expansão legítima ainda não refletida no config.
- Recomendação: Confirmar se o recurso na região inesperada é intencional (ação manual).

### `GOV-SEM-PROTECAO-EXCLUSAO` — RDS sem proteção contra exclusão

- Serviço: RDS · pontos-base: 45
- DeletionProtection desligada: um clique errado apaga o banco.
- Pode ser intencional quando: Banco de teste descartável.
- Recomendação: Ativar proteção contra exclusão no RDS (ação manual).

### `GOV-SEM-TAGS` — Recurso sem tags obrigatórias

- Serviço: EC2 · pontos-base: 25
- Sem Owner/Environment/CostCenter (configurável) ninguém sabe de quem é nem quanto custa.
- Pode ser intencional quando: Conta pessoal pequena pode usar outro padrão de tags — ajuste no config.
- Recomendação: Aplicar as tags obrigatórias nos recursos (ação manual).
