# diag-servidor.sh — Diagnóstico do Servidor (somente leitura)

Foto diagnóstica de uma VM Linux em português, direto no terminal: CPU,
memória e sua configuração, disco/inode, maiores consumidores, processos
Fluig/WildFly/Java e Protheus em destaque, rede resumida, serviços falhos,
OOM recente — com **veredito no topo** (semáforo OK / ATENÇÃO / CRÍTICO +
CPU, memória, disco, aplicação principal e principal atenção, legível em
10 segundos), alertas por cor **e** rótulo textual, barras de uso e
próximos passos de investigação. A saída se adapta à largura do terminal
(80 a 120 colunas) e o modo rápido mostra só o essencial; o detalhe
técnico secundário fica no `--completo`.

Feito para o dia a dia de suporte em VM de cliente: **não instala nada, não
altera nada** e roda sem root (degradando com aviso do que ficou limitado).

## Como usar em 3 passos

1. **Copie o arquivo para a VM** (scp, sessão SSH, como preferir) — é um
   único arquivo Bash, sem dependência pesada:

   ```bash
   scp diag-servidor.sh usuario@servidor:/tmp/
   ```

2. **Rode a foto rápida** (padrão, poucos segundos):

   ```bash
   bash /tmp/diag-servidor.sh
   # ou: chmod +x /tmp/diag-servidor.sh && /tmp/diag-servidor.sh
   ```

3. **Leia o veredito e o resumo no topo** e, se precisar aprofundar, rode
   o modo completo ou gere JSON para anexar ao chamado:

   ```bash
   /tmp/diag-servidor.sh --completo
   /tmp/diag-servidor.sh --json > diagnostico.json   # redirecionamento seu;
                                                     # o script não grava nada
   sudo /tmp/diag-servidor.sh --completo             # sudo é opcional
   ```

## O que ele mostra

| Seção | Conteúdo |
|---|---|
| Veredito | Semáforo geral + frase curta e 5 linhas do que importa: CPU, memória, disco (pior montagem), aplicação principal e principal atenção — cada área com seu rótulo `[OK]`/`[ATENÇÃO]`/`[CRÍTICO]` |
| Resumo | **Precisa de atenção** (alertas por gravidade) separado de **Informações (sem alerta)** (aplicações no ar e notas de limitação) |
| 1) Servidor | Distro, kernel, arquitetura, virtualização, uptime e horário do boot |
| 2) CPU e carga | Núcleos e modelo, load 1/5/15 **por núcleo**, uso **agora** por delta de duas amostras (user/system/idle), **iowait** e **steal**; pressão PSI (CPU/memória/IO) no `--completo` ou quando passa de 10%; threads e processos em D/zumbi |
| 3) Memória e swap | RAM usada/disponível por **MemAvailable** (nunca só o "free"), limite de cgroup se houver, swap usada **e atividade na janela** (swap parado ≠ problema), `swappiness` e `overcommit`; cache/buffers/slab/shmem, `dirty_ratio` e hugepages no `--completo` |
| 4) Disco e inode | Tabela de montagens locais e de rede (barra quando a largura permite, %, GB livres), **% de inodes**; no rápido, as 8 de maior uso (sempre incluindo `/`); no `--completo`, todas + maiores diretórios (profundidade 1, um filesystem, com timeout) e arquivos **apagados mas ainda abertos** |
| 5) Processos que mais consomem | Top 5 (rápido) ou top 10 (completo) por **CPU agora** (delta real de ticks na janela; 100% = 1 núcleo — não é a média de vida do `ps`) e por memória RSS, com usuário, tempo de vida e estado (R/S/D/Z) |
| 6) Aplicações em destaque | Um cartão por aplicação com **nome amigável que distingue instâncias** (ex.: *Fluig principal* na porta 8983 × *Fluig realtime* na 8888; sem porta conhecida, *instância 1/2* com PID e porta): PID, portas, usuário, tempo no ar, RSS e % da RAM, CPU agora, threads, arquivos abertos × limite, e para JVM: **-Xms/-Xmx/MaxMetaspace extraídos**, GC e diretório-base. A linha de comando completa **nunca** é exibida |
| 7) Rede (resumo) | Interfaces ativas (todas no `--completo`), estado, IP, taxa aproximada na janela, erros/drops, conexões TCP (estabelecidas/TIME-WAIT/escutando), gateway e DNS; RX/TX acumulados no `--completo` com terminal de 110+ colunas |
| 8) Serviços, OOM, usuários e limites | Unidades systemd falhas, eventos de OOM killer (24h; 7 dias no completo), sessões logadas, `ulimit` da sessão, sincronização NTP e coletas indisponíveis (nomes no rápido, motivos no completo) |
| 9) Próximos passos | Passos **de investigação somente leitura**, derivados dos alertas (máx. 3 no rápido, 4 no completo) |

A largura de exibição vem de `COLUMNS` ou do terminal (`tput cols`), com
piso de 80 e teto de 120 colunas; sem terminal (pipe/arquivo) usa 100.
Hostname longo quebra em linha própria e caminhos longos são truncados no
meio (`/opt/…/standalone`), mantendo o alinhamento das tabelas.

## Modos

| Opção | O que faz |
|---|---|
| `--rapido` | Padrão. Janela de amostragem de 1s, sem varredura de diretórios, saída enxuta (top 5 processos, até 6 alertas no resumo, detalhe técnico omitido). Meta: poucos segundos |
| `--completo` | Janela de 2s, top 10 processos exibidos, todos os alertas do resumo, PSI/detalhe de memória/configuração completa, maiores diretórios, apagados-abertos e OOM de 7 dias. Meta: até ~30s, com tetos de tempo por etapa |
| `--sem-cor` | Desliga cores e emojis (rótulos `[OK]`/`[ATENÇÃO]`/`[CRÍTICO]` continuam). Útil para colar em chamado |
| `--anonimo` | Oculta hostname, IPs, usuários e caminhos `/home/<usuario>`; diretório-base da aplicação também é ocultado. Para compartilhar a saída |
| `--json` | Um único objeto JSON no stdout (implica `--sem-cor`), chaves estáveis e números crus; campo desconhecido vira `null`. Cmdline completa nunca entra |
| `--ajuda`, `-h` | Ajuda e sai |
| `--versao` | Versão e sai |

Combinações: `--json` e `--anonimo` combinam com `--rapido`/`--completo`.
`--rapido` + `--completo` juntos é erro de uso (código 64).
Cor também desliga sozinha se a saída for redirecionada (pipe/arquivo), se
`NO_COLOR` estiver definido ou se `TERM=dumb`. Sem locale UTF-8, barras e
separadores usam ASCII (`#`/`-`).

Variáveis avançadas: `DIAG_TIMEOUT_TOTAL=<segundos>` ajusta o teto global
antes das varreduras opcionais mais lentas do modo completo;
`COLUMNS=<n>` força a largura de exibição (limitada a 80–120), útil ao
colar a saída num chamado: `COLUMNS=100 ./diag-servidor.sh --sem-cor`.

### Códigos de saída

| Código | Significado |
|---|---|
| `0` | OK — nenhum alerta |
| `1` | ATENÇÃO — pelo menos um alerta amarelo, nenhum vermelho |
| `2` | CRÍTICO — pelo menos um alerta vermelho |
| `64` | Erro de uso (opção inválida ou conflitante) |
| `70` | Erro interno (ex.: sem `/proc` — não é Linux) |
| `130` | Interrompido com Ctrl-C |

`1` e `2` **não** significam que o script falhou; refletem o semáforo e
servem para automação/checklist futuro (`./diag-servidor.sh --json; echo $?`).

## Segurança: somente leitura de verdade

- Lê `/proc`, `/sys` e arquivos de identificação; executa apenas comandos
  de consulta (`df`, `du` limitado, `ss`, `systemctl --failed`,
  `journalctl` de leitura, `who`, `uname`, `hostname`, `date`, `id`).
- **Nunca** mata processo, reinicia serviço, altera configuração, grava
  arquivo, abre porta ou envia dado pela rede. Não pede senha e não chama
  `sudo` por dentro.
- **Privacidade:** a linha de comando completa de processo nunca aparece
  (pode conter senha/token/URL interna de cliente) — só campos extraídos e
  seguros (`-Xms`, `-Xmx`, GC, diretório-base sem segredo). O JSON segue a
  mesma regra. Use `--anonimo` antes de compartilhar fora do chamado.
- **Não piora a lentidão:** amostragem curta, `timeout` em tudo que pode
  travar (`df` em NFS morto tem fallback para discos locais; `du` só no
  `--completo`, profundidade 1, um filesystem por vez, com teto global).
- **Sem root funciona:** OOM, FDs e detalhes de processos de outros
  usuários podem ficar indisponíveis — o script avisa na seção e no resumo,
  em vez de afirmar "está tudo bem". Coleta indisponível **não** piora o
  semáforo; vira ressalva explícita.
- Dependências: Bash 4+ e coreutils. `ss`, `systemctl`, `journalctl`,
  `ip`, `timedatectl`, `systemd-detect-virt` são opcionais, detectados com
  `command -v` e com fallback. Não usa Python, `jq` nem `bc`.

## Limiares do semáforo (heurística de triagem)

Amarelo = "investigar em breve / pode explicar lentidão".
Vermelho = "provável causa de incidente agora".
Todo alerta mostra o número medido junto do rótulo, para você julgar com o
contexto do cliente.

| Sinal | ATENÇÃO | CRÍTICO |
|---|---|---|
| Load1 ÷ núcleos | ≥ 0,70 | > 1,00 sustentado (load5 também > 1) |
| CPU ocupada na janela | ≥ 75% | ≥ 90% |
| Steal (hipervisor) | ≥ 5% | ≥ 15% |
| Iowait | ≥ 10% | ≥ 25% |
| Memória disponível | < 20% | < 10% (ou < 256 MiB com < 20%) |
| Swap | ≥ 25% usada ou atividade na janela | ≥ 60% **com** atividade |
| PSI memória/IO (`some avg60`) | > 10% | `full avg60` > 5% |
| Disco por montagem | ≥ 80% | ≥ 90% ou < 1 GiB livre |
| Inodes por montagem | ≥ 80% | ≥ 90% |
| Apagados-ainda-abertos | ≥ 1 GiB retido | ≥ 5 GiB retidos |
| Xmx individual ÷ RAM | > 75% | > 90% |
| Soma dos Xmx ÷ RAM | > 70% | > 90% |
| JVM sem `-Xmx` | sempre (heap implícito) | — |
| Limite de arquivos da JVM | < 8192 | < 4096 |
| Serviço systemd falho | ≥ 1 | ≥ 1 da aplicação (fluig/wildfly/protheus/java) |
| OOM killer | em até 7 dias | nas últimas 24h |
| Processos em D / zumbi | ≥ 2 / ≥ 1 | > 5 / > 10 |
| TCP TIME-WAIT / gateway IPv4 / NTP | ≥ 5000 / ausente / não sincronizado | — |

## Limites honestos

- **É uma foto do momento** (janela de 1–2s), não histórico. Se o pico já
  passou, ele não aparece; responder "o que aconteceu às 3h" exige
  atop/sysstat instalados **antes** — o script não promete isso nem instala.
- CPU "agora" é média da janela curta; pico de milissegundos pode não
  aparecer, e processo que nasceu/morreu dentro da janela pode ficar fora
  do top (CPU dele aparece como `-`).
- RSS inclui páginas compartilhadas; somar RSS de vários processos
  superestima o consumo real. RSS acima do Xmx pode ser normal (metaspace,
  threads, buffers diretos) — o script mostra os dois lado a lado, sem
  condenar só por isso.
- Identificação de Fluig/WildFly/Protheus é heurística por nome do
  processo e sinais na linha de comando (`fluig`, `jboss`, `wildfly`,
  `appserver`, `protheus`...). Processo com nome muito customizado pode
  não ser reconhecido; sem root e com `hidepid`, processo de outro usuário
  pode nem aparecer — ausência aqui não prova que o serviço caiu. O nome
  amigável (*principal* × *realtime*) é inferido só pela porta escutando
  (8983/8080/8443/80/443 × 8888); sem porta visível (ex.: sem root para o
  `ss -p`), as instâncias são numeradas com PID — confira antes de agir.
- Inode pode aparecer como `-` quando o filesystem não reporta inodes
  (ex.: overlay/btrfs em alguns ambientes).
- Maiores diretórios: só profundidade 1, só alvos padrão e diretório-base
  da aplicação, só acima de 100 MiB, com timeout — é ponto de partida para
  investigar, não o mapa completo do disco. Sem root, subestima.
- Não anexa na JVM (sem `jcmd`/`jstat`/thread dump/heap dump): heap é o
  **configurado** (`-Xmx`), não o usado dentro da JVM. Investigação
  profunda de GC continua sendo passo manual, com cuidado.
- Limiares são ponto de partida para VM de aplicação, não sentença:
  disco a 85% num volume de logs pode ser rotina de um cliente e emergência
  em outro. O número sempre acompanha o rótulo.
- Testado em Ubuntu (container/VM) com e sem root; a arquitetura evita
  assumir distro, systemd, PSI ou ferramentas opcionais, mas RHEL/Oracle
  Linux de cliente merecem uma primeira execução acompanhada.

## Arquivos desta pasta

- `diag-servidor.sh` — o script (arquivo único, executável)
- `exemplo-saida.txt` — saída de exemplo do modo completo em 100 colunas,
  com **todos os dados fictícios** (dois Fluig — principal e realtime —,
  Protheus, hostname longo e disco em atenção)
- `agente1-pesquisa.md` / `agente2-arquitetura.md` — pesquisa e
  especificação que originaram o script
- `PROMPT.md` — prompt interno do pipeline que produziu esta entrega
