# MotorVigia — monitoramento preditivo de motores industriais

> **Projeto de estudo de Carlos Eduardo Borges Cabral**, analista de serviço cloud
> (Linux), estudante de Engenharia de Software. Inspirado nos conceitos públicos de
> IoT industrial — ativo, telemetria, estado/comando, regras, alerta e dashboard.
>
> **Transparência desde o início:** Carlos **não** trabalhou na WEG nem usou a
> plataforma WEGnology em produção. A telemetria do MotorVigia é **simulada**, gerada
> por um serviço próprio com cenários de falha controlados, e isso é dito abertamente
> em qualquer apresentação. Nenhum cliente, máquina real ou resultado de economia é
> afirmado. O objetivo é aprender o domínio construindo — e mostrar o que foi
> construído, com os limites ditos.
>
> Este documento é a **referência única** do projeto: problema, MVP, arquitetura,
> cobertura dos conhecimentos estudados, roadmap e material de apresentação.
> Enquanto uma parte não estiver construída e testada, o verbo certo é
> "estou construindo" ou "desenhei assim" — nunca "já está pronto".
>
> **Estado atual (2027-01-01):** já construídos e testados — o back-end em
> Python (`motorvigia/`: simulador com cenários, ingestão/ETL bronze/prata/ouro
> em SQLite, modelo de anomalia z-score com drift, alertas com histerese e
> deduplicação, ordens de serviço, API REST, cliente MQTT, Docker e manifestos
> Kubernetes; 36 testes automatizados verdes) e a página interativa
> (`pagina/index.html`, simulação no navegador). Ainda são **desenho/evolução**,
> não código: núcleo Java/Spring, front React/PWA, Maven/PMD/DBUnit/Jira,
> usuários com papéis/JWT, PostgreSQL, gestão de mudanças com aprovação,
> relatórios exportáveis e precisão/recall medidos. A matriz da seção 7 pontua
> o **desenho** do MVP; onde o item ainda não foi construído, ele é meta de
> estudo, não feito consumado.

**Resumo em 5 linhas:** motores elétricos costumam avisar antes de quebrar —
vibração, temperatura e corrente mudam horas ou dias antes —, mas planta sem
monitoramento contínuo só descobre na parada. O MotorVigia recebe telemetria
(simulada) via MQTT, trata e agrega os dados, calcula um score de risco com regras
de limite + modelo simples de detecção de anomalia, gera alerta com contexto e abre
ordem de serviço para a manutenção agir antes da quebra. Dashboard de KPIs de
confiabilidade, gestão de mudanças de parâmetro e acompanhamento do próprio modelo
completam o MVP. É a evolução natural do Sentinela Ops: sair do "caiu/não caiu"
para "está adoecendo, com que tendência e qual o risco".

---

## 1. Nome e posicionamento

**MotorVigia** — *monitoramento preditivo de motores industriais*.

Nome em português, direto e fácil de falar numa entrevista: ele **vigia** o motor,
não promete milagre. Sem marca de terceiros, sem promessa de diagnóstico industrial
e sem título que o autor não tenha. O tom de apresentação é humilde: estudando,
construindo, aceitando sugestões de quem vive manutenção industrial.

### Por que esta ideia (e não as alternativas)

Três ideias foram comparadas contra os 28 conhecimentos específicos estudados:

| Ideia | Cobertura forte | Parcial | Veredito |
|---|:---:|:---:|---|
| **MotorVigia** (preditivo de motores) | **22** | 6 | **Escolhida** — telemetria de ativo no centro, ML e gestão de serviços naturais, evolução direta do Sentinela Ops |
| Energia Clara (eficiência energética) | 18 | 10 | Fácil de explicar, mas ML, serviços e mudanças ficam periféricos |
| Linha Certa (qualidade/rastreabilidade) | 21 | 7 | Forte em qualidade, mas domínio de processo distante da experiência atual e mais fácil de errar falando |

---

## 2. Problema

Motor elétrico é o coração de boa parte da indústria. Quando ele para sem aviso, a
linha para junto: produção perdida, manutenção corretiva emergencial e corrida
atrás de peça. Plantas pequenas e médias muitas vezes só fazem manutenção corretiva
ou preventiva por calendário, sem acompanhar os sinais que antecedem a falha:

- **vibração** subindo em rampa (desgaste, desalinhamento, desbalanceamento);
- **temperatura** fora do padrão para a carga (sobrecarga, ventilação deficiente);
- **corrente** oscilando ou acima do nominal;
- **horímetro** acumulando sem plano de manutenção por uso.

Esses sinais existem antes da quebra. Sem monitoramento contínuo, ninguém vê — e a
primeira "notificação" é a linha parada.

**O que o MotorVigia faz com isso:** transforma telemetria contínua em alerta
antecipado **com contexto** (qual motor, qual sinal desviou, quão grave, desde
quando, causa provável) e em ordem de serviço com responsável e prazo, para a
equipe planejar a intervenção numa janela programada em vez de apagar incêndio.

### Base de domínio (estudada em fontes públicas)

O desenho espelha, em escala de estudo, o fluxo genérico de uma plataforma IoT
industrial: o dispositivo publica seu **estado** (*state*) via **MQTT/REST**, um
motor de regras/workflows aplica a lógica, **dashboards** mostram, análise/ML roda
sobre o histórico e **comandos** (*commands*) voltam para o dispositivo. Conceitos
do setor incorporados ao estudo: manutenção por condição/preditiva, gateway e
periféricos, edge vs. nuvem, store-and-forward (guardar sem rede e enviar depois),
limiares com histerese, saúde do ativo, linha do tempo de eventos, ordem de
manutenção (CMMS simplificado), multi-planta e integração de saída com sistemas
terceiros. Protocolos citados com cuidado: MQTT e REST são o confirmado publicamente
na WEGnology; OPC UA e Modbus são padrões do setor (gateway lê o campo e publica
para cima), **não** afirmados como conectores nativos da plataforma.

Casos reais do setor que inspiram o desenho (citados como casos publicados, nunca
como resultado próprio): manutenção preditiva de ativos rotativos com sensores de
vibração/temperatura; gestão de frota por horímetro com alertas automáticos e
integração ao ERP; eficiência energética por máquina/turno; OEE
(Disponibilidade × Performance × Qualidade); monitoramento remoto multi-planta.

---

## 3. Público e personas

Cliente imaginado: indústria pequena/média com parque de motores relevante e equipe
de manutenção enxuta. É projeto de estudo — nenhum cliente real é afirmado.

| Persona | Necessidade | O que usa |
|---|---|---|
| **Técnico de manutenção** | Saber onde ir primeiro e registrar o que fez | Alerta no celular (PWA), histórico do motor, reconhecer alerta, fechar ordem de serviço (inclusive como falso positivo) |
| **Gestor de manutenção/operações** | Decidir onde investir e cobrar prazo | KPIs de confiabilidade, alertas por equipe/turno/motor, relatórios, aprovação de mudanças de limite |
| **Operador** | Ver de relance se a linha está bem | Semáforo simples: normal, atenção, crítico |
| **Administrador** | Configurar sem bagunçar | Cadastro de planta/setor/linha/motores, usuários e papéis, limites iniciais e criticidade |

---

## 4. Funcionalidades do MVP

MVP fechado em 11 itens. O que não está aqui está no roadmap (seção 12), dito como
roadmap — não como pronto.

1. **Cadastro de ativos e acesso** — planta → setor → linha → motor (potência,
   rotação e corrente nominais, criticidade), usuários com papéis
   (`operador`, `manutencao`, `gestor`, `admin`).
2. **Simulador de telemetria honesto** — serviço Python que gera leituras de
   vibração, temperatura, corrente, rotação e horímetro por motor, com cenários
   nomeados (`operacao-normal`, `desgaste-rolamento`, `sobrecarga`,
   `superaquecimento`, `falha-sensor`), ruído plausível e publicação via MQTT.
   Inclui store-and-forward simulado (queda de rede → fila local → envio atrasado
   com timestamp original).
3. **Ingestão + ETL básico** — consumo MQTT, validação e limpeza (schema, faixa
   física, duplicada, atrasada, congelada), gravação em camadas bronze/prata/ouro,
   agregações de 1 min/1 h e política de retenção/downsampling.
4. **Dashboard em tempo quase real** — semáforo dos motores, tendência por sinal,
   histórico comparável e drill-down setor → linha → motor; alerta novo chega por
   SSE, sem polling.
5. **Score de risco + alertas** — regras de limite com persistência e histerese
   combinadas a modelo de ML de detecção de anomalia; alerta com severidade, causa
   provável em linguagem simples ("vibração em tendência de alta há 6 h") e ciclo
   de vida novo → reconhecido → em atendimento → resolvido, sem duplicar alerta
   aberto do mesmo motor/causa.
6. **Ordem de serviço simples** — gerada do alerta (automática no crítico, manual no
   atenção), com responsável, prazo/SLA por severidade, pausa justificada
   (aguardando peça/janela) e registro da ação — a ponte com a gestão de serviços
   que Carlos já vive no trabalho.
7. **KPIs e relatórios** — disponibilidade, MTBF, MTTR, tempo médio de resposta a
   alerta, % de ordens no prazo, alertas por equipe/turno/motor; relatório
   exportável por período (também é a integração de saída em escala honesta).
8. **Gestão de mudanças de parâmetro** — alterar limite de alerta ou criticidade
   exige solicitação com justificativa, aprovação de outro papel (quem pede não
   aprova), aplicação versionada e trilha de auditoria, com possibilidade de reverter.
9. **Acompanhamento do modelo de IA** — versão em uso, precisão/recall/F1 na base
   simulada rotulada, falsos positivos marcados pela manutenção e indicador simples
   de drift das leituras recentes. Retreino manual e versionado, nunca silencioso.
10. **Base de engenharia visível** — APIs REST documentadas (OpenAPI), testes
    unitários com mocks e de integração com DBUnit, análise estática PMD, build
    Maven, CI a cada push, containers com healthcheck e observabilidade do próprio
    sistema (logs estruturados, métricas, health). Sistema de monitoramento que não
    se monitora não convence ninguém.
11. **PWA mobile-first** — instalável e responsivo, pensado para o técnico no chão
    de fábrica receber, reconhecer e fechar a ordem pelo celular.

---

## 5. Arquitetura

### Princípios (e cortes deliberados)

- **Poucos serviços, papéis claros.** Microserviço é consequência de
  responsabilidades que escalam e falham diferente — gerar telemetria, ingerir,
  decidir alerta/negócio e pontuar risco. São 4 serviços próprios + broker + banco.
  Doze serviços para 20 motores simulados seria inflar currículo, não arquitetura.
- **Um banco no MVP, com dono claro.** PostgreSQL compartilhado; cada tabela tem um
  serviço dono que escreve nela. Banco por serviço é evolução documentada.
- **Assíncrono onde é fluxo, síncrono onde é pergunta.** Telemetria por MQTT;
  score de ML e APIs do front por REST. Sem Kafka/RabbitMQ no MVP: o MQTT já é o
  barramento.
- **Tudo roda local com um comando** (`docker compose up`). Kubernetes reaproveita as
  mesmas imagens; cloud é onde a mesma composição roda depois, sem redesenho — o que
  muda é configuração (TLS, segredo, backup), não código.
- **Explicável antes de inteligente.** Alerta diz qual sinal, desde quando e quanto
  desviou. Regra + anomalia simples, nunca caixa-preta prometendo diagnóstico.
- **Degrada, não para.** Se o ML cair, a regra de limite continua alertando e a tela
  mostra "score indisponível" — nunca um número inventado.

### Diagrama

```mermaid
flowchart LR
    subgraph BORDA["Borda (simulada)"]
        SIM["simulador-sensores<br/>Python<br/>cenários de falha"]
    end
    subgraph INGESTAO["Ingestão e dados"]
        MQ["Mosquitto<br/>broker MQTT"]
        ING["ingestao-etl<br/>Python<br/>valida, limpa, agrega"]
    end
    subgraph NUCLEO["Núcleo"]
        CORE["core-api<br/>Java 21 + Spring Boot<br/>ativos, alertas, OS,<br/>mudanças, KPIs, auth"]
        ML["ml-risco<br/>Python + FastAPI<br/>score de anomalia"]
    end
    DB[("PostgreSQL<br/>bronze / prata / ouro")]
    WEB["web<br/>React + TypeScript + PWA"]

    SIM -- "publica state<br/>motorvigia/ativos/{id}/state" --> MQ
    MQ -- "assina state" --> ING
    ING -- "grava bronze/prata/ouro" --> DB
    ING -- "POST /predict (features)" --> ML
    ML -- "score 0-100 + versão" --> ING
    ING -- "POST /internal/avaliacoes" --> CORE
    CORE -- "lê/escreve negócio" --> DB
    CORE -- "publica command" --> MQ
    MQ -- "entrega command" --> SIM
    WEB -- "REST /api/v1 + SSE" --> CORE
```

**Frase de entrevista:** "o simulador publica o estado de cada motor via MQTT; a
ingestão valida, grava em camadas e pede o score ao serviço de ML; o núcleo em Java
decide se vira alerta, abre ordem de serviço e serve o dashboard; comandos voltam
pelo MQTT para o dispositivo simulado."

### Serviços e comunicação

| Serviço | Stack | Responsabilidade | Não faz |
|---|---|---|---|
| `simulador-sensores` | Python | Gera telemetria com cenários e publica `state`; recebe `commands` e confirma (`ack`) | Regra de alerta, banco |
| `ingestao-etl` | Python | Assina MQTT, valida/limpa, grava bronze→prata, agrega ouro, monta features, pede score | Decidir alerta, servir usuário |
| `core-api` | Java/Spring Boot | Negócio: usuários/papéis, ativos, limites, alertas, ordens, mudanças, auditoria, KPIs, API pública | Consumir telemetria, treinar modelo |
| `ml-risco` | Python/FastAPI + scikit-learn | Serve o modelo: features → score, versão e fatores principais | Gravar alerta, conhecer usuário |
| `web` | React/TypeScript (Vite) | Dashboard, detalhe do motor, alertas, ordens, KPIs; PWA | Regra de negócio |
| `mosquitto` / `postgres` | Imagens oficiais | Broker MQTT; persistência em camadas + negócio | — |

Comunicação: simulador→ingestão por MQTT QoS 1 (duplicata tratada na ingestão, por
idempotência); ingestão→ML e ingestão→core por REST interno autenticado; core→
simulador por MQTT `commands`; web→core por REST com JWT + SSE para alerta novo.
Sem service discovery nem API Gateway no MVP (o `core-api` é a única porta pública);
contratos versionados e documentados no OpenAPI.

### Ingestão IoT: estado, comando e volume honesto

Tópicos próprios, no desenho conceitual público do domínio (não é uso nem
compatibilidade com plataforma de terceiros):

```text
motorvigia/ativos/{ativoId}/state         simulador publica, ingestão assina
motorvigia/ativos/{ativoId}/commands      core-api publica, simulador assina
motorvigia/ativos/{ativoId}/commands/ack  simulador confirma a execução
motorvigia/sistema/heartbeat              serviços sinalizam que estão vivos
```

Payload de estado com `ativoId`, `ts` (relógio do dispositivo), `seq` (sequência por
ativo — detecta duplicata, atraso e buraco), `ligado`, vibração (mm/s), temperatura
(°C), corrente (A), rotação (rpm) e horímetro (h). Comandos têm nome + payload
(`reconhecer-alarme`, `reduzir-rotacao`, `definir-cenario` — este último é a peça
de demonstração: trocar o cenário pela tela e ver vibração, score e alerta
subirem) e são gravados com quem emitiu, quando e o `ack`. *Last will* marca motor
"sem comunicação" em vez de congelar o último valor fingindo normalidade.

**Volume, sem blefe:** 20 motores × 1 leitura/5 s ≈ 345 mil leituras/dia. Isso não
é Big Data. O que se demonstra são os conceitos que viram Big Data em escala:
ingestão contínua, série temporal, validação em fluxo, agregação/downsampling,
retenção e consulta por janela — e onde apertaria primeiro (particionamento por
tempo, banco de série temporal).

### ETL em três camadas (medallion em escala de estudo)

| Camada | Guarda | Regra | Retenção MVP |
|---|---|---|---|
| **Bronze** | Payload cru (`jsonb`) + `recebido_em` | Imutável; é a prova do que chegou | 7 dias |
| **Prata** | Leitura limpa e tipada, com flag de qualidade (`ok`, `fora-de-faixa`, `duplicada`, `congelada`, `atrasada`) | Só entra o validado; o que falhou fica marcado, não some | 90 dias |
| **Ouro** | Agregações 1 min/1 h (média/mín/máx/desvio, score) | É o que dashboard, KPI e relatório leem | 1 min: 90 dias; 1 h: sem prazo |

Jobs de agregação idempotentes (rodar de novo recalcula igual). Features do ML saem
de prata/ouro — o modelo nunca lê bronze. Exportação CSV/API de uma janela é a
saída para terceiros em escala honesta.

### Modelagem de dados (resumo)

Hierarquia `planta → setor → linha → ativo_motor` (id natural da etiqueta, ex.
`MOT-014`, o mesmo do tópico MQTT); `usuario` com papel e senha BCrypt;
`limite_alerta` versionado (mudar limite não reescreve o passado);
`bronze.leitura_bruta`, `prata.leitura` (PK `(ativo_id, seq)`, índice
`(ativo_id, ts desc)`) e `ouro.leitura_1min/1h`; decisão em `avaliacao_risco`
(score, nível, versão do modelo, fatores), `modelo_ml`, `alerta`, `ordem_servico`,
`feedback_alerta`, `solicitacao_mudanca`, `comando_dispositivo` e `auditoria`.
Regras: tempo sempre `timestamptz` com `ts` do dispositivo separado de
`recebido_em`; nada de `DELETE` em alerta/ordem/auditoria (status muda, histórico
fica); migrações versionadas (Flyway), nunca alteração na mão.

### UML e padrões

Classes de domínio (`AtivoMotor`, `LimiteAlerta`, `AvaliacaoRisco`, `Alerta`,
`OrdemServico`, `SolicitacaoMudanca`, `Usuario`) com máquina de estados **dentro da
entidade**: status só muda pelos métodos (`reconhecer`, `resolver`, `fechar`,
`aprovar`), transição inválida lança exceção de domínio — e é isso que o teste
unitário com mock verifica. Sequência central: cenário de desgaste → `state` a cada
5 s → bronze/prata → janela de 1 min fecha → features → `POST /predict` → score →
core grava avaliação → regra de persistência (score alto por 3 janelas + limite
cruzado) → alerta crítico sem duplicar → SSE para o técnico → reconhecer (comando
MQTT + `ack`) → ordem de serviço com SLA.

Padrões onde entram de verdade: **MVC** na API/front; **Strategy** nos cenários do
simulador e nas regras de severidade; **Observer** na publicação de alertas (SSE);
**Factory** na criação de cenários/alertas; **State** implícito nos ciclos de vida.

### ML: anomalia simples, produtizada e acompanhada

Não é "prever a falha" (sem histórico real, ninguém prevê). É **detecção de
anomalia**: quanto a janela atual foge do comportamento normal, combinado à regra:
`risco = max(score_ml, score_regra_de_limite)`, em escala 0–100.

- **Features** por motor (janela de 1 min + contexto): média/desvio de vibração,
  temperatura e corrente; tendência de vibração/temperatura em 1 h e 6 h (degradação
  é rampa, não pico); corrente ÷ nominal; temperatura acima da esperada para a
  carga; % ligado e partidas; horímetro e horas desde a última ordem. Mesmo código
  monta feature no treino e na inferência (módulo compartilhado).
- **Modelo MVP:** Isolation Forest (scikit-learn) treinado só com operação normal —
  dispensa exemplo de falha rotulado, que é a situação real de quem começa.
  Evolução: classificador supervisionado (ex. Random Forest) comparado por métrica
  quando houver feedback acumulado. Fatores principais por desvio ("vibração +2,8
  desvios") são a explicabilidade suficiente para o alerta.
- **Produtização:** treino offline → artefato versionado (`modelo-vN.joblib` +
  métricas) → `ml-risco` carrega a versão ativa → toda avaliação grava a versão que
  pontuou → tela "Modelo" mostra versão, métricas e saúde. Métrica sempre com o
  aviso "base simulada".
- **Acompanhamento:** drift por comparação de distribuição das features recentes vs.
  treino (média/desvio, PSI simples); taxa de falso positivo pelo feedback da
  manutenção; alertas por motor/semana; tempo até reconhecer. Drift alto = "o mundo
  mudou ou o sensor quebrou" — olhar humano antes de retreinar.

### Containers, pods e cloud

Docker Compose sobe tudo localmente: imagem por serviço, Dockerfile multi-stage,
versão fixada (nada de `:latest`), usuário não-root, healthcheck, `restart:
unless-stopped`, log no stdout, volume só onde há estado, rede interna (só web,
core-api e MQTT expõem porta). Manifestos Kubernetes (kind/k3s local) reaproveitam
as imagens: `Namespace`, `Deployment` + `Service` por serviço, `Ingress` com TLS só
para web/core, `ConfigMap`/`Secret`, PVC para o Postgres de estudo, probes de
readiness/liveness e requests/limits por pod; HPA é evolução. Com 20 motores, uma
réplica sobra — duas no core é para demonstrar rolling update, e isso é dito.
Cloud: notebook (R$ 0) → VPS pequena com o mesmo Compose + HTTPS + backup, se um dia
aprovado → gerenciado só com cliente real pagando. Segredo nunca no Git, porta de
banco nunca pública, backup com restore testado.

### Segurança (SDLC seguro)

BCrypt + JWT curto com refresh e bloqueio por tentativas; RBAC checado no backend
(nunca só escondendo botão); segredos em ambiente/Secret/cofre, fora de Git, log e
tela; HTTPS e MQTT autenticado com TLS fora do local; validação de schema e faixa
física em toda entrada, queries parametrizadas; dependências fixadas e varridas no
CI (Dependency-Check, `pip-audit`), PMD/linters reprovando build; logs estruturados
sem segredo; auditoria de ação sensível; rate limit em login/API/comandos; dados
pessoais mínimos com desenho pensando LGPD; modelagem de ameaça leve (STRIDE por
fronteira) revisada por sprint. Segurança entra como critério de aceite da história
e teste negativo acompanha o feliz (papel errado recebe 403).

### Testes e ferramentas de apoio

TDD nas regras de alerta e score; JUnit + Mockito (mocks) no unitário; DBUnit na
integração com banco; PMD e Maven no build/CI; pytest no Python; cenários nomeados
do simulador como dado reproduzível de teste ponta a ponta (mesmo cenário → mesmo
alerta esperado). Git com branches, commits descritivos, PR e CI a cada push;
backlog e board no Jira (ou quadro equivalente).

---

## 6. Stack

Escolhida a partir do que Carlos já sabe — nada de stack nova por vaidade. O salto
do projeto é de arquitetura e domínio, não de ferramenta desconhecida.

| Camada | Tecnologia | Por quê |
|---|---|---|
| Núcleo de negócio | **Java 21 + Spring Boot** | Reaproveita o ContaCore; é onde Maven, PMD, Mockito e DBUnit fazem sentido de verdade |
| Simulador, ingestão/ETL, ML | **Python** (+ FastAPI, scikit-learn) | Linguagem natural de dados/ML; Carlos já programa em Python |
| Web / mobile | **React + TypeScript** (Vite), PWA | Stack do portfólio atual; PWA cobre o técnico no MVP |
| Mensageria IoT | **MQTT** (Eclipse Mosquitto) | Padrão leve publish/subscribe do domínio, com QoS e last will |
| Banco | **PostgreSQL 16** (bronze/prata/ouro) | Relacional + série temporal agregada num banco só, com dono por tabela |
| Containers/orquestração | **Docker Compose**; manifestos **Kubernetes** | Roda local com um comando; pods demonstram probe, limite, segredo e rolling update |
| Qualidade/CI | **Git, Maven, PMD, JUnit/Mockito, DBUnit, pytest, Jira** | Ferramentas de apoio da lista, no fluxo real de build e teste |
| Observabilidade | Logs JSON, métricas, health (Actuator/FastAPI) | Repertório real de analista cloud/Linux aplicado ao produto |

---

## 7. Matriz de cobertura dos 28 conhecimentos

Critério honesto: **● forte** = central no produto ou demonstrável de verdade no MVP
(código, tela, pipeline ou processo que dá para mostrar e explicar);
**◐ parcial** = aparece, mas simulado, periférico, adaptado ou em fase posterior.
Resultado do desenho: **22 fortes, 6 parciais, 0 ausentes** — e os 6 parciais são
explicáveis um a um sem constrangimento.

| # | Conhecimento específico | Força | Justificativa (onde aparece) |
|---|---|:---:|---|
| 1 | Plataforma IoT WEGnology | ◐ | Arquitetura inspirada nos conceitos públicos (ativo, estado MQTT/REST, regras, dashboard); sem acesso nem experiência na plataforma real — dito abertamente. |
| 2 | Ferramentas de apoio (JIRA, PMD, Maven, Mocks, DBUnit) | ● | Backlog/board, build Maven, PMD no CI, unitário com mocks e integração com DBUnit no fluxo de desenvolvimento. |
| 3 | Big Data básico | ◐ | Ingestão contínua, série temporal, agregação/downsampling e retenção demonstram o conceito; volume simulado, sem escala real. |
| 4 | Sistemas de controle da qualidade | ◐ | Indicadores de confiabilidade da manutenção e qualidade do dado/alerta; não é controle estatístico de processo produtivo. |
| 5 | Git | ● | Branches, commits descritivos, pull requests e CI a cada push. |
| 6 | Cloud | ● | Serviços containerizados prontos para nuvem (healthcheck, logs, métricas, segredo fora do código), portáveis sem redesenho. |
| 7 | Análise orientada a objetos (UML) | ● | Diagrama de classes do domínio e sequência telemetria → alerta → ordem, refletidos no código. |
| 8 | Modelagem de banco de dados | ● | Modelo relacional de ativos/usuários/ordens + telemetria em bronze/prata/ouro com agregações e índices por consulta. |
| 9 | ETL básico | ● | Ingestão MQTT com validação/limpeza (faixa, duplicada, atrasada), transformação e carga agregada para KPI/relatório. |
| 10 | DevOps (containers, pods, microserviços, suporte ao DEV) | ● | Cinco serviços separados em containers/pods, CI, probes, limites de recurso e observabilidade. |
| 11 | Desenvolvimento orientado a testes (TDD) | ● | Regras de alerta e score escritas com teste antes; suítes unitária e de integração no CI. |
| 12 | Design Patterns: MVC, GoF | ● | MVC na API/front; Strategy (cenários/severidade), Observer (alertas/SSE) e Factory onde o desenho pede. |
| 13 | Ciclo de desenvolvimento seguro de software | ● | Auth/RBAC, validação de entrada, segredos fora do código, dependências varridas, auditoria e teste negativo. |
| 14 | Desenvolvimento de APIs | ● | REST documentado (OpenAPI) para ativos, leituras, alertas, ordens e KPIs, com contrato interno versionado. |
| 15 | Desenvolvimento de aplicações de ML | ● | Detecção de anomalia sobre sinais agregados, treinada nos cenários e servida como serviço próprio. |
| 16 | Modelagem, produtização e acompanhamento de modelos IA | ● | Modelo versionado e servido via API, com precisão/recall, falsos positivos e indicador de drift. |
| 17 | Administração de containers | ● | Imagens fixadas, compose/manifestos, healthcheck, restart policy, logs e limites por serviço. |
| 18 | Desenvolvimento front-end | ● | Dashboard React/TypeScript responsivo: semáforo, tendências e drill-down setor → linha → motor. |
| 19 | Linguagens de programação | ● | Java/Spring no núcleo, Python em simulador/ETL/ML e TypeScript no front — stack que Carlos já usa. |
| 20 | Planejamento da equipe | ◐ | Projeto solo: papéis e capacidade planejados por "chapéu" (produto, dev, QA, operação); não é equipe real. |
| 21 | SCRUM | ◐ | Backlog priorizado, sprints de 2 semanas, review e retrospectiva adaptados a estudo solo (seção 8). |
| 22 | UX básico | ● | Semáforo legível de relance, alerta com causa em linguagem simples e fluxo do técnico pensado para celular. |
| 23 | Conceitos de programação e debug | ● | Logs estruturados, métricas, health e cenários reproduzíveis para depurar o fluxo MQTT → regra → alerta. |
| 24 | Desenvolvimento e gestão de serviços | ● | Ciclo alerta → ordem de serviço com severidade, responsável, prazo/SLA conceitual e registro da ação. |
| 25 | Processo de gerenciamento de mudanças | ● | Mudar limite/criticidade exige solicitação, justificativa, aprovação de outro papel e trilha de auditoria. |
| 26 | Elaboração de especificação funcional | ● | Especificação resumida na seção 10: atores, casos de uso e regras de alerta e ordem. |
| 27 | Desenvolvimento mobile (Android/iOS) | ◐ | PWA instalável e responsivo cobre o técnico no MVP; app nativo é roadmap, não promessa. |
| 28 | Indicadores, relatórios e visualização de equipes e KPIs | ● | Dashboard de disponibilidade, MTBF, MTTR e resposta a alerta por equipe/turno/motor, com relatório exportável. |

Tetos que não se força: plataforma proprietária sem acesso (1), volume simulado (3),
projeto solo (20, 21) e mobile como PWA (27) são parciais por natureza — dizer isso
é mais forte do que fingir cobertura total.

---

## 8. Roadmap em sprints SCRUM

SCRUM adaptado a estudo solo, dito assim na entrevista: não há equipe, há uma pessoa
usando chapéus diferentes (Product Owner ao priorizar, dev ao construir, QA ao testar
com cenários, operação ao cuidar de containers/CI). O valor é disciplina de escopo e
entrega incremental, não cerimônia.

- **Capacidade realista:** sprints de 2 semanas dimensionadas para o tempo livre de
  quem trabalha em tempo integral (referência inicial: 6–8 h/semana). Se a capacidade
  cair, corta-se escopo da sprint — não qualidade nem teste.
- **Definition of Ready:** caso de uso/regra escritos e critério de aceite
  verificável (ex.: "cenário de desgaste gera alerta crítico em até X minutos de
  simulação").
- **Definition of Done:** CI verde, testes passando, PMD sem erro novo, fluxo
  demonstrável e uma linha de documentação do entregue. Nenhum incremento apresentado
  com CI vermelho.
- **Board:** backlog priorizado (Jira ou equivalente), WIP de 1 item grande por vez.
  Review = mostrar o incremento funcionando; retrospectiva = nota curta do que travou
  e do que foi aprendido do domínio.

Prioridade: primeiro o fluxo mais fino de ponta a ponta (telemetria → tela), depois
alerta, ordem, inteligência e gestão. Cada sprint termina com algo mostrável.

| Sprint (2 sem.) | Incremento mostrável | Itens principais |
|---|---|---|
| **1 — Fundação e dado** | Um motor simulado aparece na tela com leitura ao vivo | Cadastro de ativos/usuários/papéis; simulador (cenário normal) via MQTT; ingestão com validação; série temporal; dashboard mínimo com semáforo; Git, CI e containers desde o dia 1 |
| **2 — Tendência e alerta** | Cenário de desgaste gera alerta com contexto | Cenários de falha; gráficos de tendência e drill-down; regras com histerese/deduplicação; alerta com severidade, causa e ciclo de vida; testes das regras (TDD, mocks) |
| **3 — Ordem e mobile** | Alerta crítico vira ordem tratável pelo celular | Ordem automática/manual com responsável e prazo; PWA do técnico (reconhecer, registrar ação, falso positivo); notificação de crítico; auditoria de status |
| **4 — ETL, KPIs e relatórios** | Gestor enxerga confiabilidade por período | Agregações 1 min/1 h, retenção/downsampling; KPIs por equipe/turno/motor; relatório exportável; DBUnit e PMD consolidados no CI |
| **5 — ML e acompanhamento** | Score de risco entra no alerta, com métrica | Dataset rotulado dos cenários; modelo de anomalia servido via API; score combinado à regra; tela do modelo (versão, precisão/recall, falsos positivos, drift) |
| **6 — Mudanças, segurança e fechamento** | MVP apresentável de ponta a ponta | Solicitação/aprovação de mudança com auditoria; revisão de segurança; observabilidade completa; roteiro de apresentação ensaiado com cenário pré-carregado |

---

## 9. Apresentação

### Pitch de 60 segundos (texto falável)

> "Eu sou analista de serviço cloud, trabalho com Linux e estou estudando Engenharia
> de Software. Para aprender IoT industrial na prática, estou construindo o
> MotorVigia, um projeto de estudo de monitoramento preditivo de motores. A ideia é
> simples: quando um motor começa a adoecer, sinais como vibração, temperatura e
> corrente mudam antes da quebra — mas, sem monitoramento, ninguém vê. No meu
> projeto, a telemetria é simulada, e eu digo isso abertamente: um simulador publica
> as leituras via MQTT, o backend processa, calcula um score de risco com regras e
> um modelo simples de anomalia, gera alerta com severidade e abre ordem de serviço
> para a manutenção agir antes da parada. Eu não trabalhei com a plataforma
> WEGnology; estudei os conceitos públicos — ativo, telemetria, alerta, dashboard —
> e construí a minha versão para aprender, juntando com o que já faço de cloud,
> containers e desenvolvimento. Aceito sugestões de melhoria."

Falar devagar, sem decorar palavra por palavra. Os três pontos que precisam sair:
(1) problema real, (2) telemetria simulada assumida, (3) sem experiência com
WEGnology — estudo próprio.

**Versão de 20 segundos:** "O MotorVigia é meu projeto de estudo de IoT industrial:
telemetria simulada de motores via MQTT, score de risco com regras e ML simples,
alerta e ordem de serviço para a manutenção agir antes da quebra. Construí para
aprender o domínio juntando cloud, desenvolvimento e operação."

### Roteiro de 3 minutos

**Preparação:** sistema já aberto na tela inicial, com um motor em cenário de
desgaste e o alerta já gerado — ninguém espera a simulação ao vivo. Plano B: telas
conceituais e seguir falando do fluxo. Não clicar em nada não testado antes.

| Tempo | Tela | O que falar |
|---|---|---|
| 0:00–0:25 | Dashboard geral: semáforo por setor/linha | "A pergunta que ele responde não é 'o motor caiu?', é 'o motor está adoecendo?'. A manutenção vê a planta de relance: verde, amarelo, vermelho." |
| 0:25–0:55 | Detalhe do motor crítico: vibração, temperatura e corrente subindo | "Repare na tendência: a vibração vem subindo há horas e a temperatura acompanhou. É esse sinal antecipado que, sem monitoramento, ninguém vê até quebrar." |
| 0:55–1:20 | Simulador: cenário nomeado publicando via MQTT | "Transparência: a telemetria é simulada. Gero os cenários e publico via MQTT, no mesmo conceito de uma plataforma IoT real: o dispositivo publica o estado, o backend consome. Assim testo alerta e modelo sem hardware." |
| 1:20–1:50 | Alerta: severidade, causa provável, score, desde quando | "O score combina regra de limite com um modelo simples de anomalia — simples de propósito, e eu sei explicar onde ele acerta e onde quebra." |
| 1:50–2:20 | Ordem de serviço no PWA: responsável, prazo, reconhecer, registrar | "Alerta sem ação não resolve. O técnico recebe no celular, reconhece, inspeciona e registra — inclusive se foi falso positivo, e isso volta para acompanhar o modelo." |
| 2:20–2:45 | KPIs e modelo: disponibilidade, MTBF, MTTR; versão, precisão/recall | "Para o gestor, confiabilidade; e eu acompanho o próprio modelo: versão em uso, métricas e falsos positivos marcados pela manutenção." |
| 2:45–3:00 | Arquitetura em uma tela e fechamento | "Por baixo: serviços containerizados, APIs REST, série temporal com agregação e retenção, testes e CI. É projeto de estudo — não trabalhei com a WEGnology, estudei os conceitos e construí minha versão. O próximo passo seria dado real de sensor, e eu sei o que mudaria. Aceito sugestões." |

Nunca: esperar a simulação acontecer ao vivo; abrir código sem ser pedido; prometer
precisão do modelo; citar economia de empresa alguma como resultado do projeto.

### Perguntas prováveis de entrevista — respostas honestas e curtas

1. **"Você já usou a plataforma WEGnology?"** — "Não, e prefiro ser transparente:
   nunca trabalhei com a WEGnology nem na WEG. Estudei a documentação pública e o
   domínio de IoT industrial e construí um projeto próprio inspirado nesses
   conceitos. Com acesso à plataforma real, já chego entendendo o desenho geral e o
   vocabulário."
2. **"Os dados são reais?"** — "É telemetria simulada, e eu digo isso na
   apresentação: cenários nomeados com ruído e tendência, publicados via MQTT. Com
   sensor real mudaria a origem do dado e a calibração dos limites; o fluxo de
   ingestão, regra e alerta continua o mesmo conceito."
3. **"Que modelo de ML e qual a precisão?"** — "Detecção de anomalia simples sobre
   sinais agregados, explicável de propósito. Meço precisão/recall na base simulada
   rotulada e registro falsos positivos. Não prometo precisão industrial: com dado
   real de falha, raro e desbalanceado, a modelagem seria outra — e eu sei disso."
4. **"Isso é Big Data?"** — "Não em escala real, e eu não afirmo que é. Demonstro os
   conceitos: ingestão contínua, série temporal, agregação/downsampling e retenção.
   Escala distribuída de verdade eu ainda não operei."
5. **"Tem aplicativo mobile?"** — "No MVP é PWA instalável e responsivo para o
   técnico. Nativo Android/iOS é roadmap; só faria sentido com necessidade real, como
   offline prolongado."
6. **"Por que microserviços num projeto desse tamanho?"** — "Os papéis são
   naturalmente diferentes — publicar, ingerir, decidir, pontuar, apresentar — e
   separar me fez exercitar MQTT, containers e observabilidade de verdade. Num
   produto real pequeno eu avaliaria começar mais simples; sei que microserviço tem
   custo de operação."
7. **"Como o alerta não vira spam?"** — "Persistência e histerese (não é leitura
   isolada), deduplicação (um alerta aberto por motor/causa, atualizado) e severidade
   com contexto para o técnico julgar. Falso positivo marcado volta como métrica."
8. **"Como você testou?"** — "Regras e score com teste antes; unitário com mocks,
   integração com DBUnit, PMD no CI, build Maven. E os cenários nomeados do
   simulador reproduzem o mesmo caso para conferir se o alerta sai quando deveria."
9. **"E se o sensor parar de mandar dado?"** — "Ausência também é sinal: motor ligado
   sem telemetria além do esperado gera alerta de comunicação, separado do alerta de
   condição. Leitura atrasada/duplicada é tratada na ingestão sem quebrar a série."
10. **"Próximo passo?"** — "Dado real de um sensor, mesmo simples, para calibrar
    limite com realidade; histórico de falhas rotulado pela manutenção; integração
    com um sistema de manutenção existente. E ouvir sugestões de quem vive isso."

---

## 10. Especificação funcional resumida

### Atores

| Ator | Faz no sistema |
|---|---|
| Operador | Vê o semáforo dos motores; não altera nada |
| Técnico de manutenção | Recebe e reconhece alerta, executa e fecha a ordem registrando a ação (ou falso positivo) |
| Gestor | Vê KPIs/relatórios, aprova mudanças de limite, acompanha ordens e prazos |
| Administrador | Cadastra estrutura, motores, usuários/papéis, limites e criticidade |
| Simulador de telemetria (sistema) | Publica leituras via MQTT conforme o cenário; representa sensor/gateway |
| Serviço de ML (sistema) | Recebe sinais agregados e devolve score de risco + versão do modelo |

### Casos de uso

- **UC01 Cadastrar ativo** — admin cadastra setor → linha → motor com nominais,
  criticidade e limites.
- **UC02 Receber telemetria** — sistema consome MQTT, valida/limpa, grava série
  temporal e atualiza agregações.
- **UC03 Acompanhar a planta** — operador/gestor vê semáforo e tendência por motor.
- **UC04 Gerar alerta** — desvio (regra e/ou score) cria alerta com severidade e
  causa provável.
- **UC05 Tratar alerta** — técnico reconhece e assume o atendimento.
- **UC06 Executar ordem** — técnico registra a ação e fecha, ou marca falso positivo
  com justificativa.
- **UC07 Solicitar mudança de parâmetro** — outro papel aprova/recusa; tudo auditado.
- **UC08 Consultar KPIs/relatório** — confiabilidade e alertas por equipe/turno/motor,
  com exportação.
- **UC09 Acompanhar o modelo** — versão, precisão/recall, falsos positivos e drift.

### Regras de negócio — alerta

- **RN-A1** Alerta só nasce com persistência acima do limite (histerese), nunca por
  leitura isolada.
- **RN-A2** Severidade: *atenção* = tendência de desvio sem risco imediato;
  *crítico* = limite crítico cruzado ou score alto; define prazo e notificação.
- **RN-A3** No máximo um alerta aberto por motor + causa; leituras novas atualizam o
  existente.
- **RN-A4** Contexto obrigatório: motor, sinal, valor, limite, desde quando e causa
  provável em linguagem simples.
- **RN-A5** Ciclo novo → reconhecido → em atendimento → resolvido; reconhecer não
  resolve; resolver exige ordem fechada ou normalização sustentada com justificativa.
- **RN-A6** Motor ligado sem telemetria além do esperado gera alerta de comunicação,
  distinto do de condição.
- **RN-A7** Crítico não reconhecido no prazo de resposta escala para o gestor.

### Regras de negócio — ordem de serviço

- **RN-O1** Alerta crítico gera ordem automática; atenção pode virar ordem manual.
- **RN-O2** Toda ordem tem responsável (pessoa ou equipe/turno) e prazo por
  severidade; ordem sem responsável não existe.
- **RN-O3** Fechar exige registrar o que foi feito; falso positivo exige
  justificativa e alimenta a métrica do modelo — sem retreino automático.
- **RN-O4** Pausa "aguardando peça/janela" com motivo registrado e visível no
  relatório.
- **RN-O5** Criação, atribuição, status e fechamento auditados; nada é apagado.

---

## 11. Gestão de mudanças, serviços e KPIs

### Mudanças

Dois tipos, tratados separadamente:

- **Parâmetro do produto** (limite, criticidade): quem pede não aprova. Solicitação
  com justificativa → análise de impacto simples (quantos alertas recentes mudariam)
  → aprovação de outro papel → aplicação versionada (valor antigo/novo, quem, quando)
  → reversível. Conversa direto com a rotina real de analista de serviço cloud.
- **Escopo do projeto:** só entre sprints, salvo defeito que impeça a apresentação.
  Ideia nova vai ao backlog; para entrar no MVP, algo de tamanho parecido sai. Troca
  de versão do modelo segue o mesmo espírito: métrica comparada e registro, para
  poder voltar atrás.

### Serviços: do alerta à ordem, com SLA conceitual

O serviço é "manutenção orientada por condição": alerta é o incidente potencial,
ordem é o atendimento. Fluxo: **detectar → alertar com contexto → reconhecer →
atender → resolver com registro → aprender** (causa real e falso positivo voltam
para limite e modelo). SLA de estudo — não é compromisso contratual; desenha
priorização e escalonamento:

| Severidade | Exemplo | Reconhecer | Atendimento iniciado | Escalonamento |
|---|---|---|---|---|
| Crítica | Vibração acima do limite crítico, score alto | 30 min | 4 h | Sem reconhecimento → gestor; sem atendimento → gestor + registro de risco aceito |
| Atenção | Tendência de alta há horas, dentro do limite | 1 turno | Próxima janela de manutenção | Vira crítico se continuar; revisão semanal dos abertos |
| Comunicação | Motor ligado sem telemetria | 1 turno | 24 h | Persistindo, é falha de monitoramento, não do motor |

Relógio começa na criação do alerta; pausa só com motivo registrado e aparece no
relatório; fechar sem registro não conta como resolvido.

### KPIs

**Do produto** (gestor da planta imaginada): disponibilidade e paradas não
planejadas; MTBF e MTTR; tempo médio de resposta a alerta e % de ordens no prazo por
severidade; qualidade do alerta (precisão/recall na base simulada, % de falsos
positivos, alertas por equipe/turno/motor). Qualidade do dado (leituras válidas ×
descartadas) também é KPI — medição ruim gera decisão ruim.

**Do projeto** (Carlos acompanhando o estudo): meta da sprint cumprida ou não, com o
motivo; lead time do item e itens abertos há mais de uma sprint; saúde de engenharia
(CI verde, testes, defeitos pós-"pronto"); e o principal, por ser estudo: uma nota de
aprendizado do domínio por sprint.

---

## 12. Limites honestos e o que fica para depois

### O que este projeto NÃO é (e nunca será afirmado)

- ❌ Experiência com a plataforma WEGnology, com a WEG ou com clientes industriais.
- ❌ Sistema em produção monitorando máquinas reais, ou economia gerada para alguém.
- ❌ Diagnóstico industrial de verdade (espectro de vibração/FFT, falha de rolamento
  com precisão, IA de diagnóstico): aqui é simulação + regra/tendência simples.
- ❌ Big Data em escala, "milhões de dispositivos" ou tempo real garantido.
- ❌ Suporte nativo afirmado de OPC UA/Modbus/Sparkplug em plataforma de terceiros
  (não confirmado em fonte pública); o confirmado é MQTT + REST.
- ❌ Marca, logo ou endosso de terceiros; o projeto tem nome próprio e é "inspirado
  no domínio".
- ❌ Título de especialista ou qualquer nível que o autor não tenha.

### Fora do MVP (roadmap dito como roadmap)

App nativo Android/iOS; hardware e protocolos reais de chão de fábrica (sensor
físico, gateway de borda, Modbus/OPC UA); multi-tenant real e planos comerciais;
modelo por tipo de motor e aprendizado com histórico real de falhas; integração com
ERP/CMMS existente; digital twin 3D e análise espectral; eficiência energética por
motor como módulo futuro; Kafka, banco por serviço e API Gateway dedicado.

### Por que é um nível acima dos projetos atuais — sem ser inviável

Sentinela Ops responde "está no ar ou caiu?"; o MotorVigia responde "está
degradando, com que tendência e qual o risco?" — série temporal, tendência e
anomalia. AssetWatch acompanha evento raro e previsível (vencimento); aqui o dado é
contínuo e ruidoso, exigindo ETL, agregação e retenção. ContaCore é uma API
transacional; aqui são serviços com papéis distintos conversando por MQTT/REST, com
containers/pods e observabilidade. E ML entra como parte do sistema — treinado,
versionado, servido e acompanhado — não como enfeite. Continua viável porque
reaproveita exatamente a stack e o repertório de operação que Carlos já tem; o dado
simulado elimina custo e risco de hardware.

---

## 13. Próximos passos

1. **Aprovar este desenho** (nome, MVP de 11 itens e roadmap de 6 sprints) — ou
   ajustar escopo antes de escrever código.
2. **Sprint 1:** fundação e dado — cadastro, simulador via MQTT, ingestão validada,
   dashboard mínimo, com Git/CI/containers desde o primeiro dia.
3. **Construir sprint a sprint**, cada uma terminando demonstrável, com testes verdes
   e nota de aprendizado; matriz de cobertura revisada ao fim de cada sprint (forte
   só quando estiver demonstrável de verdade).
4. **Ensaiar a apresentação** com o roteiro de 3 minutos e cenário pré-carregado,
   incluindo as respostas honestas da seção 9.
5. **Só então decidir publicação** (página de apresentação e código), após QA visual
   desktop/mobile e conferência das páginas ao vivo como visitante — nada vai ao ar
   sem essa conferência e sem aprovação final.
6. **Evolução de estudo:** sensor real simples para calibrar limites, histórico
   rotulado pela manutenção e integração com sistema existente — nesta ordem.

### Frases seguras para fechar qualquer apresentação

- "É um projeto de estudo meu, inspirado em IoT industrial. Não trabalhei com a
  plataforma WEGnology; estudei os conceitos e construí a minha versão para aprender."
- "A telemetria é simulada, com cenários de falha controlados — é assim que testo
  alerta e modelo sem hardware, e eu sei o que mudaria com dado real."
- "Estou estudando Engenharia de Software e construindo projetos para aprender na
  prática. Sugestões de melhoria são bem-vindas."

---

## Apêndice — fontes públicas consultadas na pesquisa

WEG/WEGnology (oficiais): página da Plataforma IoT WEGnology
(https://www.weg.net/institutional/BR/en/digital-solutions/solutions/wegnology);
documentação técnica — o que é a WEGnology, protocolo MQTT, comandos de dispositivo
e gateways/periféricos (https://docs.app.wnology.io/); catálogo WEG Digital
Solutions e material do Motion Fleet Management (https://static.weg.net/); caso
publicado de horímetro em empilhadeiras (https://www.weg.net/digital/blog/?p=1664).
Setor: OPC Foundation (https://opcfoundation.org/faq/), documentação MQTT e OEE
(IBM). Não confirmado e, portanto, não afirmado: suporte nativo a OPC UA/Modbus na
plataforma, uso de Sparkplug, preços/planos e arquitetura interna além do público.
