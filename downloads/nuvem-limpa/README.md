# ☁️ NuvemLimpa

Scanner AWS **somente leitura** em Python, com relatório em português: encontra
desperdício (recurso parado custando dinheiro) e risco (porta aberta, disco sem
criptografia, banco sem backup), estima a economia com as premissas visíveis e
ordena as recomendações por impacto.

**Ele nunca apaga, para, altera ou cria nada na conta.** Ele aponta; quem
decide e executa é você.

> Estou estudando e construindo este projeto para aprender DevOps na prática,
> um passo de cada vez. Sugestões, correções e ideias são muito bem-vindas. 🙂
> English summary: [README.en.md](README.en.md)

## Demo offline (sem credencial, sem rede)

```bash
pip install .
nuvemlimpa demo                 # conta fictícia, mesmas regras do scan real
nuvemlimpa checks               # catálogo dos 26 checks
```

A demo gera `relatorios/demo-relatorio.html|json|md` a partir de uma conta
100% fictícia (58 recursos, nota 40/100, 3 achados críticos, economia
potencial estimada de até US$ 126,27/mês). Os dados fictícios passam pelo
**mesmo motor de regras** do scan real — se uma regra quebrar, a demo muda e
o teste golden acusa. A página pública em `docs/` lê o JSON dessa demo.

## Scan na sua conta

1. Crie um usuário ou role dedicado (ex.: `nuvemlimpa-leitura`) com a política
   mínima em [`docs/iam-policy.json`](docs/iam-policy.json) — só ações
   `Describe*`/`List*`/`Get*` enumeradas, sem curinga em ação.
2. Configure o perfil do jeito que você já usa (`aws configure`, SSO, IAM
   Role da máquina). O NuvemLimpa **nunca pede, guarda ou imprime credencial**,
   e nenhum comando aceita chave/senha como argumento.
3. Rode:

```bash
nuvemlimpa scan --profile minha-conta                 # região padrão sa-east-1
nuvemlimpa scan --all-regions --format html,json,md --output ./relatorios/
nuvemlimpa scan --fail-on alta                        # CI: exit 1 se houver alta/crítica
nuvemlimpa scan --baseline relatorios/relatorio.json  # novo / persistente / resolvido
nuvemlimpa scan --config nuvemlimpa.toml              # limiares, tags, câmbio, supressões
```

Exit codes: `0` ok · `1` achado acima do `--fail-on` · `2` erro de execução ·
`3` scan parcial com `--strict`. Se um serviço/região falhar (permissão,
throttling), o relatório sai com o que conseguiu e declara o que faltou.

Sobre a política: `Resource: "*"` é necessário porque ações `Describe/List`
da AWS, em geral, não aceitam restringir por recurso; a proteção está na
lista de ações ser só leitura. As políticas gerenciadas `SecurityAudit` e
`ReadOnlyAccess` também funcionam como atalho, mas leem **muito mais** que o
necessário. O scanner lê só metadados de configuração — nunca conteúdo de
bucket, dado de banco nem segredo. O relatório real contém nomes/IDs de
recursos: trate como inventário da conta e não publique sem revisar. O ID da
conta só entra com `--incluir-conta`.

## Como a garantia somente-leitura funciona (3 camadas)

1. **IAM**: política mínima acima, só leitura enumerada.
2. **Código**: coletores só chamam métodos de uma allowlist por serviço; um
   wrapper recusa em runtime qualquer método fora dela.
3. **Teste**: varredura AST falha se aparecer verbo mutante
   (`delete_`, `terminate_`, `modify_`…) no código, e um teste cruzado garante
   que toda ação da política corresponde a uma chamada que o código faz.

## O que ele verifica (26 checks)

Custo (8): EC2 parada, EBS solto, EBS gp2, IP elástico livre, snapshot antigo,
snapshot órfão, RDS parado/snapshot manual antigo, S3 sem lifecycle
(qualitativo, sem número inventado).
Segurança (14): porta sensível aberta, security group aberto em tudo, porta
web aberta (informativa), EBS/snapshot/RDS/S3 sem criptografia, RDS público,
RDS sem backup, bucket público/sem bloqueio, S3 sem versionamento, IAM sem
MFA, chave IAM antiga/nunca usada, IMDSv1.
Governança (4): tags obrigatórias, RDS sem proteção contra exclusão, RDS sem
Multi-AZ (informativo), recurso fora das regiões esperadas.

Catálogo completo com falso-positivo documentado: [`docs/checks.md`](docs/checks.md)
ou `nuvemlimpa checks`. Todo achado carrega evidência e o *por que* da
severidade (fatores e pesos, nada de número mágico). A nota de saúde (0–100,
conceito A–F) é indicador de conversa, não auditoria; scan parcial nunca
ganha conceito A.

## Economia estimada, sem promessa

Preços públicos de referência versionados em
`src/nuvemlimpa/pricing/catalogo.json` (fonte e data no arquivo; `us-east-1`
como referência declarada quando a região não está no catálogo). Cada achado
mostra fórmula e premissas; snapshot é **teto** ("até US$ X/mês"), porque
cobra pelo dado incremental. O total soma só o maior valor por recurso —
**sem dupla contagem** (volume solto gp2 conta uma vez; disco de EC2 parada
conta no volume). Sem câmbio configurado, mostra só USD: nada é buscado na
rede.

## Limites honestos

- **Estimativa ≠ fatura**: sem desconto de Savings Plans/RI, sem imposto, sem
  câmbio automático. Serve para priorizar, não para prometer.
- **Foto do momento**: não sabe se o recurso parado é reserva intencional nem
  se o bucket público é site estático — por isso evidência, falso-positivo
  documentado e supressão justificada com expiração.
- **Sem métricas de uso nesta versão**: EC2 ligada mas ociosa (CPU ~0) entra
  numa próxima versão com CloudWatch; hoje ele pega o desperdício estrutural.
- **Não é auditoria de conformidade**: não substitui AWS Config, Security
  Hub, Trusted Advisor nem revisão profissional.
- **Permissão é do dono da conta**: ele não cria usuário nem política sozinho.
- Tamanho de bucket S3 não é medido (não lê conteúdo): sem lifecycle, o
  achado é informativo e qualitativo no scan real (sem número inventado);
  com tamanho conhecido, sobe para baixa.

Roadmap declarado (não está pronto): checks com CloudWatch, preços via Price
List API (opt-in), SARIF, múltiplas contas via AssumeRole somente-leitura.
Nunca: ação corretiva automática.

## Desenvolvimento e testes

Runtime: só `boto3` (e ele só é importado no scan real; a demo nem toca
nele). Testes rodam com a biblioteca padrão, sem instalar nada:

```bash
python3 -m unittest discover -s tests -t . -v
# ou, com as dependências de dev: pip install -e ".[dev]" && pytest
```

Cobertura: cada check com caso positivo e negativo (incl. fronteiras de
limiar), scoring, economia e anti-dupla-contagem, coletores com clientes
falsos e falha parcial (integração com `moto` roda quando instalado),
guarda somente-leitura, escape de HTML, exit codes, baseline/supressões,
demo sem boto3/credencial e golden file da demo.

## Estrutura

```
src/nuvemlimpa/   CLI, config, modelos, scoring, pricing/, collectors/,
                  rules/ (custo, segurança, governança), report/, demo/
docs/             demo pública estática (index.html + assets/), iam-policy.json, checks.md
tests/            suíte automatizada + golden da demo
```

Licença MIT. Feito estudando DevOps — se algo estiver errado ou puder
melhorar, me conta. ☁️
