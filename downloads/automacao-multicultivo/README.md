# Atualização assistida do Multicultivo — `atualiza-multicultivo.sh`

Executável interativo em português (um único arquivo Bash) que funciona como
**copiloto com travas** para atualizar o Multicultivo (TOTVS Agro) em
Linux/TCLOUD, na **VM CORE**. Ele prepara, valida, registra e desfaz o que
ele mesmo fez; as decisões perigosas continuam humanas.

> **Estado atual: desenvolvido e testado somente com mocks/fixtures
> fictícias. Nunca foi executado em servidor real.** Antes de qualquer uso
> em janela real, siga o roteiro de homologação no fim deste documento e
> responda às perguntas em aberto do estudo (`agente1-estudo-pdf.md`, seção 5).

Base: `agente1-estudo-pdf.md` (estudo do PDF oficial) e
`agente2-arquitetura.md` (arquitetura implementada aqui).

## O que ele corrige em relação ao script do PDF

| Risco no PDF | Correção neste executável |
|---|---|
| Para o serviço e apaga `data/log/tmp` **antes** de baixar ~846 MB | Baixa, valida e descompacta **antes** de parar; o downtime só começa com o instalador pronto |
| Loop infinito de download, `curl` sem `--fail` | No máximo 3 tentativas, `curl --fail`, timeouts explícitos, retomada de `.part`, protocolos forçados a https (redirect não rebaixa) e URL fora do argv do `curl` (não aparece em `ps`) |
| `rm -rf data/log/tmp` sem cópia | **Move** para backup com timestamp + manifesto; nada é apagado pelo executável |
| Sem validar o ZIP | Tamanho, assinatura PK, `unzip -t`, SHA-256 (conferido se informado e, na retomada, contra o hash já validado), anti zip-slip, entradas duplicadas e `install.sh` symlink/especial/setuid ou link para fora da extração rejeitados, espaço fino |
| `unzip -o` por cima de `/volume/att` reutilizado | Diretório novo por execução; extração em pasta vazia e sempre refeita do ZIP validado (extração adulterada entre cancelamento e retomada nunca é executada) |
| Confia no código de saída do `stop`/`start` | Confirma que o processo sumiu/apareceu, varre o log novo, testa a URL se informada |
| "Processo concluído com sucesso!" mesmo com `[WARNING] started with errors` | Desfechos nomeados; sucesso só com todas as evidências; alerta = código 20 |
| Instalador falha → serviço parado sem orientação | Menu de contingência com padrão seguro e limites declarados |
| Sem confirmação, sem resumo, colagem manual no `vi` | Perguntas mínimas, resumo, confirmações digitadas, **dry-run é o padrão** |
| Sem log, sem lock, sem estado | Log de auditoria redigido, lock com dono identificado, estado retomável |
| Caminhos/versão fixos no código | Padrões confirmados na tela; URL/versão sempre informadas pelo operador |

## Como usar

Pré-requisitos na VM: `bash`, `curl`, `unzip`, `sha256sum`, `flock`,
`pgrep`, `df`, `du`, `stat`, `find`, `readlink`, `mktemp` e utilitários
comuns (o pré-voo confere e avisa
o que faltar; nada é instalado automaticamente). Confira o arquivo antes de
executar: `bash -n atualiza-multicultivo.sh` e o checksum que você tiver
registrado ao copiar. Rode dentro de `screen`/`tmux` quando disponível, para
uma queda de SSH não interromper a atualização.

### 1. Simulação primeiro (padrão, não altera nada)

```bash
./atualiza-multicultivo.sh            # ou --dry-run
```

Faz as perguntas mínimas, o pré-voo somente leitura e mostra o resumo e o
plano completo comando a comando. **Não cria diretório, não baixa, não para
serviço, não move nada, não grava log.** Rode quantas vezes quiser.

### 2. Execução real

```bash
./atualiza-multicultivo.sh --executar
```

Mesmo no modo real, nada acontece sem as confirmações digitadas:

1. **Abertura** — confira o hostname: tem que ser a VM CORE do ambiente.
2. **Perguntas mínimas** — rótulo do chamado (opcional, sem dado sensível),
   URL do instalador da versão da vez (obrigatória, `https://`), diretório
   da aplicação (padrão `/volume/TOTVSAgro/totvs_agro_multicultivo`),
   instância (padrão `standalone`), checksum SHA-256 do ZIP (opcional) e
   URL de validação do ambiente (opcional). **Nenhuma senha é pedida.**
3. **Pré-voo somente leitura** — ferramentas, caminhos, tamanhos de
   `data/log/tmp`, espaço livre (mínimo de 3 GiB), serviço no ar, lock
   livre, execuções anteriores. Erro aqui encerra com código 3 sem alterar
   nada.
4. **Resumo + digite `ATUALIZAR`** — autoriza só a **preparação** (download
   e validação, serviço no ar). Qualquer outra resposta cancela sem criar
   nada.
5. **Download e validação** — até 3 tentativas com `curl --fail`; valida
   tamanho, assinatura, integridade, checksum (se informado), conteúdo
   seguro e espaço; descompacta em diretório novo e confere o `install.sh`.
   Falha aqui: serviço continua no ar (códigos 6/7).
6. **Trava do downtime** — digite `BACKUP-OK` (backup do banco já feito e
   confirmado **fora** do executável), `JANELA-OK` (janela aprovada e
   usuários avisados) e `PARAR`. Qualquer item não digitado encerra
   mantendo o serviço no ar, com o instalador validado guardado.
7. **Parada confirmada + backup** — para o WildFly e confirma que o
   processo sumiu (não confia só no código de saída); **move**
   `standalone/data`, `log` e `tmp` para
   `<execução>/backup-standalone-<data-hora>/` com `manifesto.txt`.
8. **Cartão de respostas + digite `INSTALAR`** — o executável mostra o
   roteiro esperado das telas do instalador (idioma `0`, caminho, **`1`
   Atualizar instância** — atenção: o padrão é `0 Adicionar` e nunca digite
   `2 Remover` —, instância, versão atual, banco) e abre o `install.sh`
   oficial **para você responder**. Nenhuma resposta é automatizada.
9. **Conferência pós-instalador** — você confirma se a tela final mostrou
   "Installation was successful" e se o caminho exibido confere. Divergência
   sem autorização = não sobe (código 12).
10. **Subida e validação em camadas** — saída do `start` (WARNING ou
    código de erro do `start` vira alerta, mesmo com processo no ar),
    processo no ar e estável, varredura do `server.log` novo e,
    se informada, a URL (2xx/3xx/401/403 = respondeu). O desfecho é nomeado
    (ver abaixo) e gravado em `resultado.txt` para anexar ao chamado.

### 3. Retomada de execução interrompida

```bash
./atualiza-multicultivo.sh --retomar atualizacao-AAAA-MM-DD_HHMMSS
./atualiza-multicultivo.sh --retomar atualizacao-AAAA-MM-DD_HHMMSS --executar
```

Sem `--executar`, só mostra onde parou e o que faria. Com `--executar`,
exige digitar `RETOMAR` e repete as travas da fase em que parou; etapas
concluídas só são puladas se o artefato conferir de novo (ZIP com
`unzip -t` + SHA-256 igual ao já validado, extração refeita do ZIP). Se a
execução já passou da parada/backup mas o serviço foi religado
manualmente, a retomada aborta (código 8) sem mover nada nem abrir o
instalador com o serviço no ar. Backup interrompido no meio da
movimentação é completado no mesmo diretório/manifesto. Como a URL
completa nunca é gravada (redação), ela é pedida de novo quando ainda
falta baixar — e conferida pelo hash. Execução já concluída não pode ser
"atualizada de novo": nova atualização = nova execução. Se parou no
instalador (inclusive por Ctrl+C), ele **nunca** é reaberto sozinho:
abre o menu de contingência.

## Desfechos e códigos de saída

A palavra "sucesso" só aparece no desfecho `CONCLUÍDO E VALIDADO`.

| Desfecho | Código |
|---|---|
| `SIMULAÇÃO CONCLUÍDA` (dry-run) | 0 |
| `CONCLUÍDO E VALIDADO` (instalador + confirmação visual + processo + log limpo + URL ok) | 0 |
| `CONCLUÍDO COM ALERTAS` (WARNING, erro no log, caminho divergente autorizado, URL com problema) | 20 |
| `CONCLUÍDO SEM VALIDAÇÃO DE URL` (validação manual pendente) | 20 |
| `CANCELADO PELO OPERADOR` | 4 |
| `FALHA ANTES DA PARADA` (pré-voo/download/ZIP — serviço nunca parado) | 3, 6 ou 7 |
| `FALHA COM SERVIÇO PARADO` (parada/backup/instalador/subida/validação) | 8–12 |
| Rollback falhou | 13 |
| Erro de uso / lock ocupado / interrompido por sinal | 2 / 5 / 130 |

## O que continua manual — e por quê

| Etapa | Por quê |
|---|---|
| **Backup do banco** (Rubrick se SQL, ou o procedimento do banco) | Responsabilidade declarada do usuário na tela do instalador; o executável só exige a declaração digitada `BACKUP-OK` e a registra com data/hora e usuário |
| **Respostas dentro do `install.sh`** | As telas podem variar por versão; o mesmo menu tem opção destrutiva (`2 Remover instância`), o padrão é a opção errada (`0 Adicionar`) e a versão informada define os scripts de banco. Quem digita é o operador, guiado pelo cartão |
| **Decisão da versão atual** (ENTER × versão específica) | Decisão técnica sobre o estado real do ambiente; errar executa scripts de banco a mais/a menos |
| **Escolha da VM/cliente, janela e aviso aos usuários** | O executável não sabe se está no ambiente certo; hostname exibido + declarações digitadas são a barreira |
| **Obtenção da URL/versão do instalador** | O PDF não explica como a nova versão é obtida; o executável recebe e confere, não inventa nem fixa versão |
| **Validação final na URL / aceite** | Só o operador (ou o cliente) confirma o uso real; por isso "sem URL informada" nunca vira sucesso total |
| **Rollback de aplicação/banco após atualização aplicada** | O PDF não descreve procedimento oficial; segue o processo TOTVS/TCLOUD. O executável só desfaz o que ele mesmo fez |
| **Limpeza de `/volume/att` antigo** | Apagar backup é decisão com prazo de guarda; o executável lista e mede, o operador apaga quando autorizado |
| **Matar processo travado, remover lock órfão** | Ações destrutivas/ambíguas exigem olho humano; o executável mostra a evidência e a instrução |

## Onde ficam os arquivos (por execução)

```text
/volume/att/
├── .atualiza-multicultivo.lock          # lock da execução ativa
└── atualizacao-AAAA-MM-DD_HHMMSS/       # permissão 700
    ├── estado.txt                       # máquina de estados (retomada)
    ├── auditoria.log                    # log completo redigido (600)
    ├── resultado.txt                    # resumo p/ anexar ao chamado (600)
    ├── installer.zip                    # ZIP baixado e validado
    ├── installer.zip.part               # só em download interrompido
    ├── extraido/                        # conteúdo do ZIP (install.sh etc.)
    └── backup-standalone-<data-hora>/
        ├── manifesto.txt
        └── data/  log/  tmp/            # movidos, nunca apagados
```

O log registra abertura, alertas, confirmações digitadas (que foram
digitadas, por quem e quando), comandos do executável em forma sanitizada,
códigos/durações, tamanho e SHA-256 do ZIP, movimentações do backup,
início/fim/código do `install.sh`, saída do `stop`/`start`, camadas de
validação e desfecho. **Nunca** entram no log: senha (nenhuma é pedida),
URL completa do instalador/validação (só host, arquivo e hash; a URL
também não vai no argv do `curl`), respostas digitadas dentro do
`install.sh`, conteúdo da aplicação/banco e trechos do `server.log`
(só a quantidade de trechos de erro; o conteúdo é exibido ao operador
na tela, não copiado para a auditoria).

## Rollback (somente do que o executável fez)

Rollback **move**, nunca apaga; **pergunta**, nunca presume; e **declara o
limite**: restaurar `data/log/tmp` não desfaz a atualização da aplicação
nem os scripts de banco.

- **Antes da parada:** nada a desfazer; diretório da execução e `.part`
  ficam para retomada ou limpeza manual.
- **Parada não confirmada:** nada foi movido nem instalado; o executável
  relata o estado real do processo e não mata processo.
- **Falha ao mover `data/log/tmp`:** desfaz as movimentações já feitas (na
  ordem inversa, conferindo o manifesto) e oferece subir o serviço de
  volta.
- **Instalador falhou/interrompido ou subida falhou:** menu de contingência
  — [1] manter parado para investigação (padrão), [2] repetir o instalador
  guiado / tentar subir de novo, [3] restaurar `data/log/tmp` e tentar
  subir (exige digitar `RESTAURAR`). Se um diretório novo ocupou o lugar,
  ele é preservado em `pos-falha-<data-hora>/` antes da restauração, nunca
  sobrescrito. Restaurar duas vezes não move nada na segunda (manifesto).
- **Rollback em si falhou:** código 13 e tela com o caminho do manifesto
  para conferir onde cada diretório está.

## Riscos e limites conhecidos

- **Divergências do próprio PDF** não são adivinhadas: versão da URL × tela
  de boas-vindas (o executável exibe a versão detectada para conferência
  visual), caminho final `Application installed on /usr/local//...` (vira
  pergunta na conferência pós-instalador) e `[WARNING] started with
  errors` (vira "concluído com alertas", nunca sucesso).
- A detecção de processo usa `pgrep -F -f` com o caminho da aplicação
  (texto literal, não regex); qualquer processo com esse caminho na linha
  de comando conta como "no ar". Se o ambiente tiver outro padrão de
  processo, a confirmação de parada/subida pode precisar de ajuste —
  validar na homologação.
- ZIP com link simbólico apontando para fora da extração é rejeitado
  antes da parada; se o instalador oficial contiver esse tipo de link
  legítimo, isso aparece na homologação e a regra precisa ser revista
  com evidência, não relaxada no escuro.
- Os tempos padrão (parada 120 s, subida 300 s, URL 600 s, download
  1800 s/tentativa) são estimativas da arquitetura; ajuste após medir uma
  atualização típica.
- Sem checksum informado, a integridade é `unzip -t` + assinatura + hash
  calculado registrado; se a TOTVS fornecer checksum oficial, informe-o.
- O executável não faz backup de arquivos/configuração da aplicação além
  de `data/log/tmp`, não atualiza banco por conta própria e não limpa
  execuções antigas.
- Rodar como root ou com `sudo` é decisão do operador; se usar `sudo`,
  quem pede a senha é o `sudo`, fora do executável.

## Testes (mocks/fixtures fictícias — nunca servidor real)

```bash
tests/run-tests.sh          # suíte completa
tests/run-tests.sh 04       # só os casos que casam com o filtro
```

Estrutura: `tests/casos/` (10 casos: T01–T19 da arquitetura + QA
adversarial do Agente 4 em `10-qa-adversarial.sh`),
`tests/mocks/` (curl, pgrep, mv, serviço WildFly e `install.sh` fictícios),
`tests/fixtures/gerar-fixture.sh` (ZIPs fictícios pequenos, gerados
localmente; requer `python3` só para gerar fixture) e `tests/lib/`.

Cobertura: dry-run não altera nada (snapshot antes/depois), confirmações
digitadas e cancelamentos (inclusive EOF em cada trava), pré-voo e
entradas hostis, download falho sem parar o serviço, ZIP
inválido/HTML/checksum/zip-slip/symlink/duplicado, parada não confirmada,
backup com manifesto (inclusive parcial retomado) e rollback de
movimentação, instalador com erro e contingência, subida com
alerta/URL ok/erro/ausente, lock (inclusive symlink plantado e daemon
herdando fd), sinais no download e no instalador, retomada (inclusive
serviço religado, ZIP trocado e extração adulterada), rollback com
destino ocupado e idempotente, vazamento de URL/credencial em
tela/log/estado/resultado/argv, log redigido e permissões.

O executável só aceita caminhos/comandos fictícios com
`MULTICULTIVO_MODO_TESTE=1` **e** todos os caminhos canônicos dentro de
`/tmp` (symlink para fora é recusado),
exibindo faixa "MODO TESTE" em todas as telas; variável de teste sem essa
flag recusa a execução. **Nunca** use o modo de teste numa VM real.

## Homologação (antes de qualquer janela real)

1. VM de laboratório descartável/snapshot, dados fictícios, instalador
   fictício ou pacote oficial em ambiente de teste autorizado — nunca
   cliente.
2. Roteiro: dry-run; execução completa; falha induzida em cada fase
   (download, ZIP, parada, backup, instalador, subida); retomada de cada
   fase; rollback; conferência de `auditoria.log` e `resultado.txt`.
3. Responder às perguntas do estudo (`agente1-estudo-pdf.md`, seção 5):
   caminhos/instância são sempre o padrão? O caminho digitado no
   instalador é mesmo `/volume/TOTVSAgro/totvs_agro_multicultivo/`? Existe
   checksum oficial? O que há em `standalone/data` e por quanto tempo
   guardar o backup? Como confirmar parada/subida de verdade neste
   ambiente (processo, porta, log, URL)? Backup do banco: quais bancos e
   em que momento? Janela/aprovação e outros serviços da topologia?
   Execução sempre como root? Espaço típico em `/volume` e duração típica
   da atualização?
4. Só depois de homologado e com as respostas acima é que se cogita uso
   assistido em janela real, com Carlos operando e o procedimento oficial
   como referência.

## Arquivos do projeto

```text
automacao-multicultivo/
├── agente1-estudo-pdf.md       # estudo do PDF (entrada)
├── agente2-arquitetura.md      # arquitetura implementada
├── atualiza-multicultivo.sh    # executável único (Bash, português)
├── README.md                   # este documento
├── PROMPT.md                   # prompt interno do pipeline (reutilizável)
└── tests/                      # suíte com mocks/fixtures fictícias
```

Nota: a arquitetura sugeria `src/` + `dist/` + `docs/`; a entrega mantém o
executável e o README na raiz da pasta, como pedido no pipeline, sem mudar
o comportamento desenhado.
