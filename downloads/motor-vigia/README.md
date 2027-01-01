# MotorVigia — monitoramento preditivo de motores industriais

Projeto de **estudo** de IoT industrial, construído por Carlos Eduardo Borges
Cabral enquanto estuda Engenharia de Software. A ideia: transformar telemetria
contínua de motores (vibração, temperatura, corrente, rotação) em score de
risco explicável, alerta com contexto e ordem de serviço para a manutenção agir
antes da parada não planejada.

## Honestidade do escopo

- **Telemetria simulada**: não há sensor, hardware nem máquina real. Um
  simulador próprio gera as leituras com cenários nomeados (`normal`,
  `degradando`, `falha`), e toda resposta da API diz isso (`origem`).
- **Sem experiência com WEG/WEGnology**: o desenho é inspirado nos conceitos
  públicos de plataforma IoT industrial (ativo, telemetria, state/commands,
  regras, alertas, KPIs). Não usa essa plataforma nem afirma compatibilidade.
- **Modelo simples de propósito**: detecção de anomalia por z-score sobre o
  comportamento normal simulado, combinada a regra de limites. Sem histórico
  real de falha, ele detecta desvio do normal simulado — não diagnostica
  equipamento de cliente nenhum.
- **Volume pequeno**: 6 motores simulados não são Big Data. O que está aqui são
  os conceitos que escalam (ingestão contínua, série temporal, agregação,
  retenção por camada), com a evolução documentada.

## Como rodar

Só Python 3 (biblioteca padrão, zero dependências para instalar):

```bash
cd motorvigia
python3 -m app servir --porta 8080          # API em http://127.0.0.1:8080
```

Em outro terminal, gere telemetria simulada e veja alertas nascerem
(MOT-003 degrada e MOT-005 está em falha no cadastro inicial):

```bash
curl -X POST localhost:8080/api/simulacao -H 'Content-Type: application/json' \
  -d '{"quantidade": 12}'
curl localhost:8080/api/motores
curl localhost:8080/api/alertas
curl localhost:8080/api/kpis
```

Ou sem subir a API, direto pela linha de comando:

```bash
python3 -m app simular --quantidade 12
python3 -m app simular --motor MOT-001 --cenario degradando --quantidade 12
```

Com token de API (recomendado fora do estudo local):

```bash
MOTORVIGIA_API_TOKEN=<segredo> python3 -m app servir
curl -H "Authorization: Bearer <segredo>" localhost:8080/api/motores
```

Com Docker (app + Mosquitto; PostgreSQL é evolução opcional):

```bash
docker compose up --build                    # app em :8080, broker em :1883
docker compose --profile evolucao up         # + PostgreSQL (exige POSTGRES_PASSWORD)
```

Kubernetes (manifestos de estudo em `k8s/`): namespace, ConfigMap, Deployment
com probes em `/api/saude`, recursos e usuário não-root, Service ClusterIP.
O token vem de Secret criado fora do Git (instrução no ConfigMap).

## Testes

```bash
python3 -m unittest discover -s tests -v
```

Cobrem simulador, ETL (validação/dedup/qualidade/agregação), score e drift,
alerta (limiar sustentado, histerese, deduplicação, escalação, ciclo de vida),
ordem de serviço, API com token (servidor real em porta efêmera) e MQTT com
mock de socket — nenhum broker ou banco externo é necessário.

## Arquitetura

```text
simulador (Strategy por cenário)
   │  payload state (MQTT opcional ou função/API, mesmo formato)
   ▼
ingestão + ETL ── bronze (bruto) → prata (limpo, qualidade) → ouro (janelas/KPI)
   ▼
features da janela → modelo de anomalia (z-score + regra, versão, drift)
   ▼
motor de alertas (sustentado + histerese + dedup) ──Observer──▶ auditoria,
   │                                                            ordem de serviço, log
   ▼
API REST (http.server) → motores, alertas, ordens, KPIs, saúde
```

Persistência em **SQLite** com modelagem documentada em `app/repositorio.py`:
`motores`, `bronze_leituras`, `prata_leituras` (PK ativo+seq), `ouro_janelas`,
`avaliacoes_risco`, `modelo_ml`, `alertas`, `ordens_servico`,
`comandos_dispositivo`, `auditoria`. Evolução: o mesmo desenho em PostgreSQL
(schemas bronze/prata/ouro) quando o volume deixar de ser simulado.

### Padrões (GoF/MVC) e onde entram

| Padrão | Onde | Para quê |
|---|---|---|
| **Strategy** | `app/simulador.py` | cenários `normal`/`degradando`/`falha` intercambiáveis sem tocar no motor simulado |
| **Factory** | `criar_cenario`, `criar_motor_simulado` | montar cenário/motor a partir do nome, com semente reproduzível |
| **Observer** | `app/alertas.py` | auditoria, ordem de serviço automática e log reagem ao alerta sem o motor conhecer os detalhes |
| **Repository** | `app/repositorio.py` | todo SQL parametrizado num lugar só; serviço não conhece tabela |
| **MVC** | `app/api.py` (Controller), `app/servico.py` + `app/dominio.py` (Model), JSON (View) | regra de negócio fora do handler HTTP |
| Máquina de estados | `app/dominio.py` | alerta/OS só mudam de status por transição válida |

### Alertas sem ruído

- **Limiar sustentado**: score ≥ 60 (atenção) ou ≥ 80 (crítico) por 3
  avaliações seguidas — pico isolado não alerta.
- **Deduplicação**: um alerta aberto por motor; avaliação nova atualiza
  ocorrências/score máximo e escala a severidade se piorar.
- **Histerese**: resolve automaticamente só abaixo de limiar − 15 por 2
  avaliações — sem vai-e-vem na borda.
- **Ciclo de vida**: `novo → reconhecido → em_atendimento → resolvido`
  (ou `descartado`). Alerta crítico abre ordem de serviço com SLA de 4 h
  (atenção: 24 h); OS: `aberta → em_execucao → concluida` (exige registrar a
  ação) ou `cancelada` (exige motivo).

### Modelo e acompanhamento

Score 0–100 = `max(score do modelo, score da regra de limites)`, sempre com
fatores legíveis ("vibração em 7,60 mm/s (+10,8 desvios do normal simulado)"),
versão do modelo (`zscore-v1.0.0`) gravada em toda avaliação e **drift**
comparando a distribuição recente das features com o baseline (PSI por
feature em `GET /api/modelo` e nos KPIs). Retreino é manual e versionado
(`ModeloAnomalia.treinar`), nunca troca silenciosa do modelo em uso.

### MQTT (opcional)

Tópicos `motorvigia/ativos/{id}/state` (telemetria) e
`motorvigia/ativos/{id}/commands` (comandos, ex. `definir-cenario`).
`app/mqtt_cliente.py` é um cliente MQTT 3.1.1 mínimo só com `socket`.
**Nada exige broker**: a ingestão aceita o mesmo payload `state` via
`POST /api/ingestao/state` ou pela função `ingerir_state`. Com o Mosquitto do
compose, o mesmo payload trafega pelo broker sem mudar o formato.

### Segurança e observabilidade

Token por variável de ambiente com comparação em tempo constante, corpo
limitado a 64 KiB, SQL sempre parametrizado, logs estruturados em JSON
(uma linha por evento) **sem segredos** — chaves sensíveis são mascaradas
antes de emitir — e trilha de auditoria das ações sensíveis.

## Endpoints

| Método e rota | O que faz |
|---|---|
| `GET /api/saude` | saúde do serviço (pública, para probe) |
| `GET /api/motores` | motores com score/nível atual e alerta aberto |
| `GET /api/motores/{id}` | detalhe: leituras, janelas ouro, avaliações, alertas, ordens |
| `GET /api/alertas?status=&ativo_id=` | alertas filtráveis |
| `GET /api/ordens?status=&ativo_id=` | ordens de serviço (com flag `vencida`) |
| `GET /api/kpis` | disponibilidade, MTBF/MTTR, qualidade dos dados, camadas, modelo+drift |
| `GET /api/modelo` | versão, algoritmo, métricas e drift do modelo |
| `POST /api/simulacao` | gera telemetria simulada `{cenario?, motor_id?, quantidade}` |
| `POST /api/ingestao/state` | ingere um payload `state` (o mesmo do MQTT) e avalia |
| `POST /api/motores/{id}/avaliacao` | recalcula o score do motor |
| `POST /api/motores/{id}/comandos` | registra comando (ex. `definir-cenario`) com trilha |
| `POST /api/alertas/{id}/reconhecer` · `/atendimento` · `/resolver` · `/descartar` | ciclo de vida do alerta |
| `POST /api/alertas/{id}/ordem-servico` | abre (ou devolve) a OS do alerta |
| `POST /api/ordens` | abre OS manual `{ativo_id, alerta_id?, responsavel?}` |
| `POST /api/ordens/{id}/iniciar` · `/concluir` · `/cancelar` | ciclo de vida da OS |

Variáveis de ambiente: `MOTORVIGIA_API_TOKEN`, `MOTORVIGIA_DB`,
`MOTORVIGIA_HOST`, `MOTORVIGIA_PORTA`, `MOTORVIGIA_MQTT_HOST`,
`MOTORVIGIA_MQTT_PORTA`, `MOTORVIGIA_SIMULACAO_INICIAL=1`,
`MOTORVIGIA_LOG_NIVEL`.

## Matriz resumida de tecnologias

| Tecnologia | Papel aqui | Estado |
|---|---|---|
| Python 3 (stdlib) | simulador, ETL, modelo, API | em uso, zero dependências |
| SQLite | bronze/prata/ouro + negócio | em uso |
| MQTT (Mosquitto) | state/commands | cliente próprio; broker opcional no compose |
| Docker / Compose | empacotar e subir local | em uso |
| Kubernetes | orquestração de estudo | manifestos em `k8s/` |
| PostgreSQL | evolução de persistência | perfil `evolucao` no compose |
| ML (z-score explicável) | score de risco + drift | em uso, versão registrada |
| React/TypeScript, Java/Spring | front e núcleo na arquitetura completa | fora deste recorte back-end |

## Estrutura

```text
app/          simulador, etl, modelo, alertas, servico, api, mqtt_cliente,
              repositorio, dominio, config, __main__ (CLI)
tests/        unittest: simulador/modelo, etl, alertas/ordens, api/mqtt
k8s/          namespace, configmap, deployment, service
Dockerfile · docker-compose.yml
```
