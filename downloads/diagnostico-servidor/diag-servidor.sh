#!/usr/bin/env bash
# =============================================================================
# diag-servidor.sh — Diagnóstico do Servidor (somente leitura)
# Versão 1.2.0 — nova seção "Configurações do Fluig (domain.xml)": pool de
# conexões do banco, timeout de transação, threads/limites do servidor web
# e heap configurado, lidos somente leitura do domain.xml do Fluig/WildFly.
#
# Foto diagnóstica de uma VM Linux em português: CPU, memória e sua
# configuração, disco/inode, maiores consumidores (CPU agora por delta de
# duas amostras), Fluig/WildFly/Java e Protheus em destaque, configurações
# do Fluig, rede resumida, serviços falhos, OOM recente e veredito com
# semáforo OK/ATENÇÃO/CRÍTICO.
#
# SOMENTE LEITURA, por construção:
#   - lê /proc, /sys, arquivos de identificação do sistema e, se existir,
#     o domain.xml do Fluig (caminho padrão ou equivalente conhecido);
#   - executa apenas comandos de consulta (df, du limitado, ss, systemctl
#     --failed, journalctl de leitura, who, uname, hostname, date, id);
#   - NÃO mata processo, NÃO reinicia serviço, NÃO altera configuração,
#     NÃO grava arquivo, NÃO abre porta e NÃO envia nada pela rede.
#
# Dependências: Bash 4+ e coreutils. Todo o resto (ss, systemctl,
# journalctl, ip, iostat...) é opcional, detectado e com fallback.
# Sem root funciona degradando com aviso. Linha de comando completa de
# processo NUNCA é exibida (pode conter senha/token de cliente); só são
# extraídos campos seguros como -Xms/-Xmx. Do domain.xml idem: o parser
# trabalha por lista branca e descarta todo o resto — senha, usuário de
# banco, URL de conexão e qualquer trecho bruto do XML nunca são exibidos,
# nem no terminal, nem no JSON, nem em mensagens de erro.
#
# Códigos de saída: 0 = OK · 1 = ATENÇÃO · 2 = CRÍTICO ·
#                   64 = erro de uso · 70 = erro interno · 130 = Ctrl-C
# =============================================================================

VERSAO="1.2.0"

# Sem "set -e": uma coleta opcional que falha não pode derrubar o relatório.
# Erros são tratados localmente em cada coletor.

# --- Opções / estado global ---------------------------------------------------
MODO="rapido"            # rapido | completo
MODO_DEFINIDO=0
SAIDA_JSON=0
SEM_COR=0
ANONIMO=0
JANELA_SEG=1             # janela de amostragem (completo usa 2)
USAR_COR=0
USAR_UTF8=0
LARGURA=100              # largura útil de exibição (80..120)
IS_ROOT=0
PIOR_NIVEL=0             # 0 ok, 1 atenção, 2 crítico
INICIO_MS=0
DURACAO_TENTHS=0
JANELA_MS=0
CLK_TCK=100
PAGE_SIZE=4096

# Alertas e coletas indisponíveis (arrays paralelos)
AL_NIVEL=(); AL_METRICA=(); AL_VALOR=(); AL_LIMIAR=(); AL_MSG=()
IND_COLETA=(); IND_MOTIVO=()
NOTAS=()

# Limiares (ver justificativas no README; percentuais em décimos quando dito)
LIM_LOAD_POR_NUCLEO_ATENCAO=70      # load1/núcleos x100
LIM_LOAD_POR_NUCLEO_CRITICO=100
LIM_CPU_USO_ATENCAO=750             # % x10
LIM_CPU_USO_CRITICO=900
LIM_STEAL_ATENCAO=50
LIM_STEAL_CRITICO=150
LIM_IOWAIT_ATENCAO=100
LIM_IOWAIT_CRITICO=250
LIM_MEM_DISP_ATENCAO=200            # % disponível x10 (abaixo = atenção)
LIM_MEM_DISP_CRITICO=100
LIM_DISCO_ATENCAO=80                # % inteiro
LIM_DISCO_CRITICO=90
LIM_INODE_ATENCAO=80
LIM_INODE_CRITICO=90
LIM_XMX_RAM_ATENCAO=700             # % x10
LIM_XMX_RAM_CRITICO=900
LIM_TIMEWAIT_ATENCAO=5000
LIM_FD_JVM_ATENCAO=8192
LIM_FD_JVM_CRITICO=4096

# --- Utilidades básicas -------------------------------------------------------
tem_comando() { command -v "$1" >/dev/null 2>&1; }

agora_ms() {
  local t
  t=$(date +%s%3N 2>/dev/null)
  case "$t" in
    ''|*[!0-9]*) t=$(( $(date +%s 2>/dev/null || echo 0) * 1000 )) ;;
  esac
  printf '%s' "$t"
}

# Executa comando de leitura com timeout (se o coreutils timeout existir).
# Uso: rodar_timeout <segundos> <comando> [args...]
rodar_timeout() {
  local seg="$1"; shift
  if tem_comando timeout; then
    timeout -k 1 "$seg" "$@" 2>/dev/null
  else
    "$@" 2>/dev/null
  fi
}

eh_inteiro() { case "$1" in ''|*[!0-9-]*) return 1 ;; -) return 1 ;; *) return 0 ;; esac; }
eh_numero()  { case "$1" in ''|*[!0-9.-]*) return 1 ;; *) return 0 ;; esac; }

# "3.20" -> 320 ; "3" -> 300 ; inválido -> vazio
dec_para_centesimos() {
  local v="$1" inteiro fracao
  v=${v//,/.}
  case "$v" in ''|*[!0-9.]*) printf ''; return ;; esac
  inteiro=${v%%.*}
  if [ "$v" = "$inteiro" ]; then fracao="00"; else fracao=${v#*.}; fi
  fracao="${fracao}00"; fracao=${fracao:0:2}
  [ -z "$inteiro" ] && inteiro=0
  printf '%s' $(( 10#$inteiro * 100 + 10#$fracao ))
}

# décimos (310) -> "31,0" ; centésimos (320) -> "3,20"
fmt_decimos() {
  local v="$1" sinal=""
  eh_inteiro "$v" || { printf -- '-'; return; }
  if [ "$v" -lt 0 ]; then sinal="-"; v=$(( -v )); fi
  printf '%s%d,%d' "$sinal" $(( v / 10 )) $(( v % 10 ))
}
fmt_centesimos() {
  local v="$1" sinal=""
  eh_inteiro "$v" || { printf -- '-'; return; }
  if [ "$v" -lt 0 ]; then sinal="-"; v=$(( -v )); fi
  printf '%s%d,%02d' "$sinal" $(( v / 100 )) $(( v % 100 ))
}
json_decimos() {  # 310 -> 31.0 ; -1/vazio -> null
  local v="$1"
  if ! eh_inteiro "$v" || [ "$v" -lt 0 ]; then printf 'null'; return; fi
  printf '%d.%d' $(( v / 10 )) $(( v % 10 ))
}
json_centesimos() {
  local v="$1"
  if ! eh_inteiro "$v" || [ "$v" -lt 0 ]; then printf 'null'; return; fi
  printf '%d.%02d' $(( v / 100 )) $(( v % 100 ))
}
json_num() { if eh_numero "$1"; then printf '%s' "$1"; else printf 'null'; fi; }
json_inteiro_ou_null() {  # -1 é sentinela de "desconhecido"
  if eh_inteiro "$1" && [ "$1" -ge 0 ]; then printf '%s' "$1"; else printf 'null'; fi
}
json_inteiro_config_ou_null() {  # config: -1 pode ser valor real (sem limite)
  if eh_inteiro "$1"; then printf '%s' "$1"; else printf 'null'; fi
}
json_bool_ou_null() {  # 1/0 -> true/false; resto -> null
  case "$1" in 1) printf 'true' ;; 0) printf 'false' ;; *) printf 'null' ;; esac
}
json_str_ou_null() {  # vazio ou "-" -> null
  case "$1" in ''|-) printf 'null' ;; *) json_str "$1" ;; esac
}

# Percentual em décimos: pct_decimos <parte> <total>
pct_decimos() {
  local parte="$1" total="$2"
  if ! eh_inteiro "$parte" || ! eh_inteiro "$total" || [ "$total" -le 0 ]; then
    printf -- '-1'; return
  fi
  printf '%s' $(( parte * 1000 / total ))
}

fmt_kib() {  # KiB -> "16,0 GiB" / "512,0 MiB" / "900 KiB"
  local kib="$1"
  eh_inteiro "$kib" || { printf -- '-'; return; }
  if [ "$kib" -ge 1048576 ]; then
    # Divide antes de multiplicar: kib gigante (config malformada) não
    # pode estourar a aritmética de 64 bits e virar valor negativo.
    printf '%s GiB' "$(fmt_decimos $(( kib / 1048576 * 10 + kib % 1048576 * 10 / 1048576 )))"
  elif [ "$kib" -ge 1024 ]; then
    printf '%s MiB' "$(fmt_decimos $(( kib * 10 / 1024 )))"
  else
    printf '%s KiB' "$kib"
  fi
}
fmt_bytes() {
  local b="$1"
  eh_inteiro "$b" || { printf -- '-'; return; }
  fmt_kib $(( b / 1024 ))
}

fmt_duracao() {  # segundos -> "12d 4h 31m" / "3h 05m" / "45s"
  local s="$1" d h m
  eh_inteiro "$s" || { printf -- '-'; return; }
  [ "$s" -lt 0 ] && s=0
  d=$(( s / 86400 )); h=$(( (s % 86400) / 3600 )); m=$(( (s % 3600) / 60 ))
  if [ "$d" -gt 0 ]; then printf '%dd %dh %02dm' "$d" "$h" "$m"
  elif [ "$h" -gt 0 ]; then printf '%dh %02dm' "$h" "$m"
  elif [ "$m" -gt 0 ]; then printf '%dm %02ds' "$m" $(( s % 60 ))
  else printf '%ds' "$s"; fi
}

truncar() {  # truncar <texto> <largura> — corta no fim, com reticências
  local texto="$1" largura="$2" reticencias="…"
  [ "$USAR_UTF8" -eq 1 ] || reticencias="..."
  if [ "$largura" -le "${#reticencias}" ]; then
    printf '%s' "${texto:0:$largura}"
  elif [ "${#texto}" -gt "$largura" ]; then
    printf '%s%s' "${texto:0:$((largura-${#reticencias}))}" "$reticencias"
  else
    printf '%s' "$texto"
  fi
}
truncar_meio() {  # truncar_meio <caminho> <largura> — mantém início e fim
  local texto="$1" largura="$2" reticencias="…"
  [ "$USAR_UTF8" -eq 1 ] || reticencias="..."
  if [ "${#texto}" -le "$largura" ]; then
    printf '%s' "$texto"
  elif [ "$largura" -le $(( ${#reticencias} + 4 )) ]; then
    truncar "$texto" "$largura"
  else
    local resto=$(( largura - ${#reticencias} ))
    local ini=$(( resto / 2 )) fim=$(( resto - ini ))
    printf '%s%s%s' "${texto:0:$ini}" "$reticencias" "${texto: -fim}"
  fi
}

sanitizar_campo() {  # remove tab/quebra de linha (delimitadores internos)
  local v="$1"
  v=${v//$'\t'/ }; v=${v//$'\n'/ }; v=${v//$'\r'/ }
  printf '%s' "$v"
}

json_escape() {
  local v="$1"
  v=${v//\\/\\\\}
  v=${v//\"/\\\"}
  v=${v//$'\n'/\\n}
  v=${v//$'\r'/\\r}
  v=${v//$'\t'/\\t}
  printf '%s' "$v"
}
json_str() { printf '"%s"' "$(json_escape "$1")"; }

# QA: expansão do próprio Bash (4+) em vez de tr — sem depender de PATH
minusculas() { printf '%s' "${1,,}"; }

ler_arquivo() {  # imprime conteúdo ou nada; nunca falha o script
  [ -r "$1" ] && cat "$1" 2>/dev/null
  return 0
}
ler_valor_sys() {  # primeiro token de um arquivo /proc/sys ou /sys
  local v=""
  [ -r "$1" ] && read -r v < "$1" 2>/dev/null
  printf '%s' "$v"
}

# --- Alertas / indisponíveis / notas ------------------------------------------
registrar_alerta() {  # nivel(1|2) metrica valor_json limiar_json mensagem
  AL_NIVEL+=("$1"); AL_METRICA+=("$2"); AL_VALOR+=("$3")
  AL_LIMIAR+=("$4"); AL_MSG+=("$5")
  [ "$1" -gt "$PIOR_NIVEL" ] && PIOR_NIVEL="$1"
  return 0
}
registrar_indisponivel() {  # coleta motivo (sem duplicar a mesma coleta)
  local i
  for i in "${!IND_COLETA[@]}"; do
    [ "${IND_COLETA[$i]}" = "$1" ] && return 0
  done
  IND_COLETA+=("$1"); IND_MOTIVO+=("$2")
  return 0
}
registrar_nota() { NOTAS+=("$1"); }

nome_nivel() {  # 0/1/2 -> ok/atencao/critico
  case "$1" in 2) printf 'critico' ;; 1) printf 'atencao' ;; *) printf 'ok' ;; esac
}
rotulo_nivel() {  # cor + emoji quando há cor; sempre com texto
  local nivel="$1" texto cor emoji
  case "$nivel" in
    2) texto="CRÍTICO"; cor="31"; emoji="🔴" ;;
    1) texto="ATENÇÃO"; cor="33"; emoji="🟡" ;;
    *) texto="OK";      cor="32"; emoji="🟢" ;;
  esac
  if [ "$USAR_COR" -eq 1 ]; then
    printf '\033[%sm%s %s\033[0m' "$cor" "$emoji" "$texto"
  else
    printf '[%s]' "$texto"
  fi
}
colorir() {  # colorir <nivel> <texto>
  if [ "$USAR_COR" -eq 1 ]; then
    local cor
    case "$1" in 2) cor="31" ;; 1) cor="33" ;; 0) cor="32" ;; *) cor="90" ;; esac
    printf '\033[%sm%s\033[0m' "$cor" "$2"
  else
    printf '%s' "$2"
  fi
}
titulo_secao() {
  linha_separadora
  if [ "$USAR_COR" -eq 1 ]; then printf '\033[1;36m %s\033[0m\n' "$1"
  else printf ' %s\n' "$1"; fi
}
# Barra de uso: barra <pct_decimos> <nivel> [largura]
barra() {
  local pct="$1" nivel="${2:-0}" largura="${3:-20}" cheio vazio i s=""
  eh_inteiro "$pct" || pct=0
  [ "$pct" -lt 0 ] && pct=0
  [ "$pct" -gt 1000 ] && pct=1000
  cheio=$(( pct * largura / 1000 ))
  vazio=$(( largura - cheio ))
  if [ "$USAR_UTF8" -eq 1 ]; then
    for ((i=0; i<cheio; i++)); do s="${s}█"; done
    for ((i=0; i<vazio; i++)); do s="${s}░"; done
  else
    for ((i=0; i<cheio; i++)); do s="${s}#"; done
    for ((i=0; i<vazio; i++)); do s="${s}-"; done
  fi
  printf '[%s]' "$(colorir "$nivel" "$s")"
}
nivel_por_pct_alto() {  # pct_decimos aten crit -> nivel (alto é ruim)
  if [ "$1" -ge "$3" ]; then printf '2'; elif [ "$1" -ge "$2" ]; then printf '1'; else printf '0'; fi
}

# --- Variáveis de coleta (DIAG_*) ---------------------------------------------
DIAG_HOSTNAME=""; DIAG_SO=""; DIAG_KERNEL=""; DIAG_ARQ=""
DIAG_UPTIME_SEG=-1; DIAG_BOOT_TEXTO=""; DIAG_VIRT=""; DIAG_CONTAINER=0
DIAG_USUARIO=""; DIAG_DATA_TEXTO=""; DIAG_DATA_ISO=""
DIAG_NUCLEOS=-1; DIAG_CPU_MODELO=""
DIAG_LOAD1_C=-1; DIAG_LOAD5_C=-1; DIAG_LOAD15_C=-1
DIAG_THREADS_RUNNING=-1; DIAG_THREADS_TOTAL=-1
DIAG_CPU_USO_D=-1; DIAG_CPU_USER_D=-1; DIAG_CPU_SYS_D=-1
DIAG_CPU_IOWAIT_D=-1; DIAG_CPU_STEAL_D=-1; DIAG_CPU_IDLE_D=-1
DIAG_PSI_CPU_SOME60_C=-1; DIAG_PSI_MEM_SOME60_C=-1; DIAG_PSI_MEM_FULL60_C=-1
DIAG_PSI_IO_SOME60_C=-1; DIAG_PSI_IO_FULL60_C=-1; DIAG_PSI_DISPONIVEL=0
declare -A MEMINFO=()
DIAG_MEM_TOTAL_KIB=-1; DIAG_MEM_DISP_KIB=-1; DIAG_MEM_USADA_KIB=-1
DIAG_MEM_USADA_D=-1; DIAG_MEM_DISP_D=-1
DIAG_SWAP_TOTAL_KIB=-1; DIAG_SWAP_USADA_KIB=-1; DIAG_SWAP_USADA_D=-1
DIAG_SWAP_IN_DELTA=-1; DIAG_SWAP_OUT_DELTA=-1
DIAG_SWAPPINESS=""; DIAG_OVERCOMMIT=""; DIAG_OVERCOMMIT_RATIO=""
DIAG_DIRTY_RATIO=""; DIAG_DIRTY_BG_RATIO=""
DIAG_HUGE_TOTAL=-1; DIAG_HUGE_LIVRE=-1
DIAG_CGROUP_LIMITE_KIB=-1; DIAG_CGROUP_ATUAL_KIB=-1
DISCOS_LINHAS=()          # montagem \t tipo \t total \t usado \t disp \t uso% \t inode% \t rede \t fs
MAIORES_DIRS_LINHAS=()    # tamanho_kib \t caminho
APAGADOS_QTD=-1; APAGADOS_KIB=-1
TOP_CPU_LINHAS=()         # cpu_decimos \t pid \t comm \t usuario \t rss_kib \t etime \t estado
TOP_MEM_LINHAS=()         # rss_kib \t pid \t comm \t usuario \t cpu_decimos \t etime \t estado \t pct_ram_decimos
APPS_LINHAS=()            # tipo \t rotulo \t pid \t usuario \t etime \t cpu_d \t rss \t threads \t estado \t xms \t xmx \t metaspace \t gc \t fds \t fd_limite \t portas \t base
DIAG_PROC_D=0; DIAG_PROC_Z=0; DIAG_PROC_TOTAL=0
REDE_LINHAS=()            # iface \t estado \t ip \t rx_bytes \t tx_bytes \t erros \t drops \t rx_Bps \t tx_Bps
DIAG_TCP_ESTAB=-1; DIAG_TCP_TIMEWAIT=-1; DIAG_TCP_LISTEN=-1
DIAG_GATEWAY=0; DIAG_NAMESERVERS=-1
SERVICOS_FALHOS_LINHAS=() # unidade \t descricao
DIAG_SERVICOS_STATUS="indisponivel"
DIAG_OOM_24H=-1; DIAG_OOM_7D=-1; DIAG_OOM_ULTIMO=""
DIAG_SESSOES=-1; DIAG_USUARIOS_LOGADOS=""
DIAG_ULIMIT_N=""; DIAG_ULIMIT_U=""; DIAG_NTP=""
# Configurações do Fluig (domain.xml) — só campos de lista branca, já
# validados pelo parser; segredo nunca chega a estas variáveis.
DIAG_FLUIG_STATUS="ausente"   # ok | ausente | ilegivel | invalido | indisponivel
DIAG_FLUIG_MOTIVO=""          # código genérico, nunca trecho do XML
DIAG_FLUIG_CAMINHO=""         # arquivo localizado ("" se nenhum)
DIAG_FLUIG_TENTADO=""         # caminho tentado via variável (só p/ terminal)
DIAG_FLUIG_ORIGEM=""          # padrao|descoberto|variavel_ambiente|processo|jboss_home
DIAG_FLUIG_RESSALVA=""
DIAG_FLUIG_TX_TIMEOUT_SEG=-1; DIAG_FLUIG_TX_ESTATISTICAS=-1
DIAG_FLUIG_DS_TOTAL=0; DIAG_FLUIG_LISTENER_TOTAL=0
DIAG_FLUIG_THREADS_TOTAL=0; DIAG_FLUIG_JVM_TOTAL=0
FLUIG_DS_LINHAS=()       # tipo perfil nome nome_omitido jndi jndi_omitido driver habilitado jta pool_min pool_max pool_inicial prefill strict_min flush bloqueio_ms ocioso_min query_seg retry retry_espera_ms xa_timeout_seg validacao_bg validacao_bg_ms validacao_match fast_fail stmt_cache stmt_share stmt_track isolamento (tab)
FLUIG_LISTENER_LINHAS=() # protocolo nome socket max_post max_header max_headers max_params max_cookies max_conexoes worker buffer_pool (tab)
FLUIG_SERVLET_LINHAS=()  # nome sessao_timeout_min max_sessoes (tab)
FLUIG_BCACHE_LINHAS=()   # nome buffer_size buffers_regiao max_regioes (tab)
FLUIG_THREAD_LINHAS=()   # origem nome io_threads core max fila keepalive_ms stack_bytes (tab)
FLUIG_BPOOL_LINHAS=()    # nome buffer_size buffers_slice max_memoria_bytes direto (tab)
FLUIG_JVM_LINHAS=()      # grupo nome heap_ini heap_max permgen_ini permgen_max xms xmx metaspace max_metaspace xss max_direct gc pausa_gc_ms ihop_pct (tab; tamanhos em KiB)
FLUIG_SOCKET_LINHAS=()   # nome porta (tab; só http/https/ajp)

# Amostras A (início da janela) para cálculo por delta
CPU_A=(); CPU_B=()
SWAP_IN_A=-1; SWAP_OUT_A=-1
declare -A PROC_TICKS_A=()   # pid -> "ticks:starttime"
declare -A NET_RX_A=() NET_TX_A=()
declare -A PORTAS_POR_PID=()
declare -A USUARIO_CACHE=()
AMOSTRA_A_MS=0

usuario_por_uid() {
  local uid="$1" nome=""
  if [ -n "${USUARIO_CACHE[$uid]:-}" ]; then printf '%s' "${USUARIO_CACHE[$uid]}"; return; fi
  if tem_comando getent; then
    nome=$(rodar_timeout 2 getent passwd "$uid" | cut -d: -f1)
  fi
  if [ -z "$nome" ] && [ -r /etc/passwd ]; then
    nome=$(awk -F: -v u="$uid" '$3==u {print $1; exit}' /etc/passwd 2>/dev/null)
  fi
  [ -z "$nome" ] && nome="$uid"
  USUARIO_CACHE[$uid]="$nome"
  printf '%s' "$nome"
}
usuario_exibicao() {  # respeita --anonimo
  if [ "$ANONIMO" -eq 1 ]; then printf 'usuario-oculto'; else printf '%s' "$1"; fi
}
sanitizar_caminho_exibicao() {  # respeita --anonimo em caminhos /home/<usuario>
  local caminho="$1"
  if [ "$ANONIMO" -eq 1 ]; then
    caminho=$(printf '%s' "$caminho" | sed 's|^/home/[^/]*|/home/usuario-oculto|')
  fi
  printf '%s' "$caminho"
}

# --- Coleta: identidade e uptime ----------------------------------------------
coletar_identidade() {
  DIAG_DATA_TEXTO=$(date '+%d/%m/%Y %H:%M:%S %Z' 2>/dev/null)
  DIAG_DATA_ISO=$(date '+%Y-%m-%dT%H:%M:%S%z' 2>/dev/null | sed 's/\([+-][0-9][0-9]\)\([0-9][0-9]\)$/\1:\2/')
  DIAG_HOSTNAME=$(ler_valor_sys /proc/sys/kernel/hostname)
  [ -z "$DIAG_HOSTNAME" ] && tem_comando hostname && DIAG_HOSTNAME=$(rodar_timeout 2 hostname)
  [ -z "$DIAG_HOSTNAME" ] && DIAG_HOSTNAME="desconhecido"
  [ "$ANONIMO" -eq 1 ] && DIAG_HOSTNAME="host-oculto"

  # /etc/os-release: ler sem executar (nunca "source" em arquivo de cliente)
  if [ -r /etc/os-release ]; then
    DIAG_SO=$(grep -m1 '^PRETTY_NAME=' /etc/os-release 2>/dev/null | cut -d= -f2- | tr -d '"')
  fi
  [ -z "$DIAG_SO" ] && DIAG_SO="Linux (distro não identificada)"
  DIAG_KERNEL=$(uname -r 2>/dev/null); DIAG_ARQ=$(uname -m 2>/dev/null)
  DIAG_USUARIO=$(id -un 2>/dev/null); [ -z "$DIAG_USUARIO" ] && DIAG_USUARIO="$(id -u 2>/dev/null)"

  local up resto btime
  read -r up resto < /proc/uptime 2>/dev/null
  DIAG_UPTIME_SEG=${up%%.*}
  eh_inteiro "$DIAG_UPTIME_SEG" || DIAG_UPTIME_SEG=-1
  btime=$(awk '$1=="btime" {print $2; exit}' /proc/stat 2>/dev/null)
  if eh_inteiro "$btime"; then
    DIAG_BOOT_TEXTO=$(date -d "@$btime" '+%d/%m/%Y %H:%M' 2>/dev/null)
  fi

  if tem_comando systemd-detect-virt; then
    DIAG_VIRT=$(rodar_timeout 2 systemd-detect-virt)
    [ -z "$DIAG_VIRT" ] && DIAG_VIRT="não detectado"
    [ "$DIAG_VIRT" = "none" ] && DIAG_VIRT="nenhuma (físico ou não detectado)"
  elif grep -qm1 'hypervisor' /proc/cpuinfo 2>/dev/null; then
    DIAG_VIRT="hipervisor (flag em /proc/cpuinfo)"
  else
    DIAG_VIRT="não detectado"
  fi
  if [ -e /.dockerenv ] || grep -qsE 'docker|kubepods|containerd' /proc/1/cgroup 2>/dev/null; then
    DIAG_CONTAINER=1
  fi
}

# --- Amostragem A/B (CPU, swap, rede, processos) -------------------------------
ler_cpu_stat() {  # imprime os campos numéricos da linha "cpu" de /proc/stat
  awk '$1=="cpu" {$1=""; print; exit}' /proc/stat 2>/dev/null
}
ler_vmstat_swap() {  # imprime "pswpin pswpout"
  awk '$1=="pswpin" {i=$2} $1=="pswpout" {o=$2} END {print i+0, o+0}' /proc/vmstat 2>/dev/null
}
amostrar_a() {
  AMOSTRA_A_MS=$(agora_ms)
  # shellcheck disable=SC2207
  CPU_A=($(ler_cpu_stat))
  read -r SWAP_IN_A SWAP_OUT_A <<EOF
$(ler_vmstat_swap)
EOF
  eh_inteiro "$SWAP_IN_A" || SWAP_IN_A=-1
  eh_inteiro "$SWAP_OUT_A" || SWAP_OUT_A=-1

  # Rede: /proc/net/dev
  local linha iface resto
  local -a f=()
  while IFS= read -r linha; do
    case "$linha" in *:*) ;; *) continue ;; esac
    iface=${linha%%:*}; iface=${iface// /}
    [ -n "$iface" ] || continue   # QA: subscript vazio em array associativo mata o shell
    resto=${linha#*:}
    # shellcheck disable=SC2206
    f=($resto)
    [ "${#f[@]}" -ge 9 ] || continue
    NET_RX_A[$iface]=${f[0]}; NET_TX_A[$iface]=${f[8]}
  done < /proc/net/dev 2>/dev/null

  # Processos: ticks (utime+stime) + starttime para delta de CPU agora
  local d pid conteudo rest
  local -a campos=()
  for d in /proc/[0-9]*; do
    [ -r "$d/stat" ] || continue
    pid=${d#/proc/}
    conteudo=$(cat "$d/stat" 2>/dev/null) || continue
    rest=${conteudo##*) }
    # shellcheck disable=SC2206
    campos=($rest)
    [ "${#campos[@]}" -ge 20 ] || continue
    PROC_TICKS_A[$pid]="$(( campos[11] + campos[12] )):${campos[19]}"
  done
}
aguardar_janela() {
  local agora decorrido falta
  agora=$(agora_ms)
  decorrido=$(( agora - AMOSTRA_A_MS ))
  falta=$(( JANELA_SEG * 1000 - decorrido ))
  if [ "$falta" -gt 0 ]; then
    sleep "$(printf '%d.%03d' $(( falta / 1000 )) $(( falta % 1000 )))" 2>/dev/null || sleep 1
  fi
}
amostrar_b_e_calcular_cpu() {
  local fim_ms
  fim_ms=$(agora_ms)
  JANELA_MS=$(( fim_ms - AMOSTRA_A_MS ))
  [ "$JANELA_MS" -le 0 ] && JANELA_MS=$(( JANELA_SEG * 1000 ))
  # shellcheck disable=SC2207
  CPU_B=($(ler_cpu_stat))

  if [ "${#CPU_A[@]}" -ge 8 ] && [ "${#CPU_B[@]}" -ge 8 ]; then
    local i total=0 d_user d_nice d_sys d_idle d_iowait d_irq d_soft d_steal
    local -a delta=()
    for i in 0 1 2 3 4 5 6 7; do
      delta[$i]=$(( CPU_B[i] - CPU_A[i] ))
      [ "${delta[$i]}" -lt 0 ] && delta[$i]=0
      total=$(( total + delta[i] ))
    done
    d_user=${delta[0]}; d_nice=${delta[1]}; d_sys=${delta[2]}; d_idle=${delta[3]}
    d_iowait=${delta[4]}; d_irq=${delta[5]}; d_soft=${delta[6]}; d_steal=${delta[7]}
    if [ "$total" -gt 0 ]; then
      DIAG_CPU_USER_D=$(pct_decimos $(( d_user + d_nice )) "$total")
      DIAG_CPU_SYS_D=$(pct_decimos $(( d_sys + d_irq + d_soft )) "$total")
      DIAG_CPU_IDLE_D=$(pct_decimos "$d_idle" "$total")
      DIAG_CPU_IOWAIT_D=$(pct_decimos "$d_iowait" "$total")
      DIAG_CPU_STEAL_D=$(pct_decimos "$d_steal" "$total")
      DIAG_CPU_USO_D=$(( 1000 - DIAG_CPU_IDLE_D - DIAG_CPU_IOWAIT_D - DIAG_CPU_STEAL_D ))
      [ "$DIAG_CPU_USO_D" -lt 0 ] && DIAG_CPU_USO_D=0
    fi
  else
    registrar_indisponivel "cpu_uso" "/proc/stat ilegível"
  fi

  local in_b out_b
  read -r in_b out_b <<EOF
$(ler_vmstat_swap)
EOF
  if eh_inteiro "$in_b" && [ "$SWAP_IN_A" -ge 0 ]; then
    DIAG_SWAP_IN_DELTA=$(( in_b - SWAP_IN_A ))
    DIAG_SWAP_OUT_DELTA=$(( out_b - SWAP_OUT_A ))
    [ "$DIAG_SWAP_IN_DELTA" -lt 0 ] && DIAG_SWAP_IN_DELTA=0
    [ "$DIAG_SWAP_OUT_DELTA" -lt 0 ] && DIAG_SWAP_OUT_DELTA=0
  fi
}

# PSI (kernel >= 4.20): pressão de CPU/memória/IO; ausência degrada em silêncio
coletar_psi() {
  local arq linha tipo resto
  for tipo in cpu memory io; do
    arq="/proc/pressure/$tipo"
    [ -r "$arq" ] || continue
    DIAG_PSI_DISPONIVEL=1
    while IFS= read -r linha; do
      # ex.: some avg10=0.00 avg60=1.23 avg300=... total=...
      local avg60=""
      case "$linha" in *avg60=*) avg60=${linha#*avg60=}; avg60=${avg60%% *} ;; esac
      [ -n "$avg60" ] || continue
      case "$tipo:$linha" in
        cpu:some*)    DIAG_PSI_CPU_SOME60_C=$(dec_para_centesimos "$avg60") ;;
        memory:some*) DIAG_PSI_MEM_SOME60_C=$(dec_para_centesimos "$avg60") ;;
        memory:full*) DIAG_PSI_MEM_FULL60_C=$(dec_para_centesimos "$avg60") ;;
        io:some*)     DIAG_PSI_IO_SOME60_C=$(dec_para_centesimos "$avg60") ;;
        io:full*)     DIAG_PSI_IO_FULL60_C=$(dec_para_centesimos "$avg60") ;;
      esac
    done < "$arq" 2>/dev/null
  done
  local v
  for v in DIAG_PSI_CPU_SOME60_C DIAG_PSI_MEM_SOME60_C DIAG_PSI_MEM_FULL60_C DIAG_PSI_IO_SOME60_C DIAG_PSI_IO_FULL60_C; do
    eh_inteiro "${!v}" || printf -v "$v" '%s' "-1"
  done
}

coletar_cpu_info() {
  DIAG_NUCLEOS=$(grep -c '^processor' /proc/cpuinfo 2>/dev/null)
  if ! eh_inteiro "$DIAG_NUCLEOS" || [ "$DIAG_NUCLEOS" -le 0 ]; then
    DIAG_NUCLEOS=$(rodar_timeout 2 nproc)
  fi
  eh_inteiro "$DIAG_NUCLEOS" || DIAG_NUCLEOS=-1
  DIAG_CPU_MODELO=$(grep -m1 -E '^(model name|Model|Hardware)' /proc/cpuinfo 2>/dev/null | cut -d: -f2- | sed 's/^ *//')
  [ -z "$DIAG_CPU_MODELO" ] && DIAG_CPU_MODELO="modelo não identificado"

  local l1 l5 l15 exec_total resto
  read -r l1 l5 l15 exec_total resto < /proc/loadavg 2>/dev/null
  DIAG_LOAD1_C=$(dec_para_centesimos "$l1")
  DIAG_LOAD5_C=$(dec_para_centesimos "$l5")
  DIAG_LOAD15_C=$(dec_para_centesimos "$l15")
  eh_inteiro "$DIAG_LOAD1_C" || DIAG_LOAD1_C=-1
  eh_inteiro "$DIAG_LOAD5_C" || DIAG_LOAD5_C=-1
  eh_inteiro "$DIAG_LOAD15_C" || DIAG_LOAD15_C=-1
  DIAG_THREADS_RUNNING=${exec_total%%/*}
  DIAG_THREADS_TOTAL=${exec_total#*/}
  eh_inteiro "$DIAG_THREADS_RUNNING" || DIAG_THREADS_RUNNING=-1
  eh_inteiro "$DIAG_THREADS_TOTAL" || DIAG_THREADS_TOTAL=-1
  coletar_psi
}
load_por_nucleo_c() {  # load em centésimos -> centésimos por núcleo
  if [ "$1" -ge 0 ] && [ "$DIAG_NUCLEOS" -gt 0 ]; then
    printf '%s' $(( $1 / DIAG_NUCLEOS ))
  else printf -- '-1'; fi
}

# --- Coleta: memória, swap e configuração --------------------------------------
coletar_memoria() {
  local chave valor unidade
  while read -r chave valor unidade; do
    chave=${chave%:}
    MEMINFO[$chave]="$valor"
  done < /proc/meminfo 2>/dev/null

  DIAG_MEM_TOTAL_KIB=${MEMINFO[MemTotal]:--1}
  DIAG_MEM_DISP_KIB=${MEMINFO[MemAvailable]:--1}
  if ! eh_inteiro "$DIAG_MEM_DISP_KIB" || [ "$DIAG_MEM_DISP_KIB" -lt 0 ]; then
    # Kernel muito antigo sem MemAvailable: aproximação clássica
    local livre=${MEMINFO[MemFree]:-0} buf=${MEMINFO[Buffers]:-0} cache=${MEMINFO[Cached]:-0}
    DIAG_MEM_DISP_KIB=$(( livre + buf + cache ))
  fi
  if eh_inteiro "$DIAG_MEM_TOTAL_KIB" && [ "$DIAG_MEM_TOTAL_KIB" -gt 0 ]; then
    DIAG_MEM_USADA_KIB=$(( DIAG_MEM_TOTAL_KIB - DIAG_MEM_DISP_KIB ))
    DIAG_MEM_USADA_D=$(pct_decimos "$DIAG_MEM_USADA_KIB" "$DIAG_MEM_TOTAL_KIB")
    DIAG_MEM_DISP_D=$(pct_decimos "$DIAG_MEM_DISP_KIB" "$DIAG_MEM_TOTAL_KIB")
  else
    registrar_indisponivel "memoria" "/proc/meminfo ilegível"
  fi

  local swap_total=${MEMINFO[SwapTotal]:--1} swap_livre=${MEMINFO[SwapFree]:--1}
  DIAG_SWAP_TOTAL_KIB="$swap_total"
  if eh_inteiro "$swap_total" && eh_inteiro "$swap_livre" && [ "$swap_total" -gt 0 ]; then
    DIAG_SWAP_USADA_KIB=$(( swap_total - swap_livre ))
    DIAG_SWAP_USADA_D=$(pct_decimos "$DIAG_SWAP_USADA_KIB" "$swap_total")
  elif [ "$swap_total" = "0" ]; then
    DIAG_SWAP_USADA_KIB=0; DIAG_SWAP_USADA_D=-1
  fi
  DIAG_HUGE_TOTAL=${MEMINFO[HugePages_Total]:--1}
  DIAG_HUGE_LIVRE=${MEMINFO[HugePages_Free]:--1}

  DIAG_SWAPPINESS=$(ler_valor_sys /proc/sys/vm/swappiness)
  DIAG_OVERCOMMIT=$(ler_valor_sys /proc/sys/vm/overcommit_memory)
  DIAG_OVERCOMMIT_RATIO=$(ler_valor_sys /proc/sys/vm/overcommit_ratio)
  DIAG_DIRTY_RATIO=$(ler_valor_sys /proc/sys/vm/dirty_ratio)
  DIAG_DIRTY_BG_RATIO=$(ler_valor_sys /proc/sys/vm/dirty_background_ratio)

  # Limite de cgroup (container/serviço limitado): v2 e depois v1
  local limite="" atual=""
  if [ -r /sys/fs/cgroup/memory.max ]; then
    limite=$(ler_valor_sys /sys/fs/cgroup/memory.max)
    atual=$(ler_valor_sys /sys/fs/cgroup/memory.current)
  elif [ -r /sys/fs/cgroup/memory/memory.limit_in_bytes ]; then
    limite=$(ler_valor_sys /sys/fs/cgroup/memory/memory.limit_in_bytes)
    atual=$(ler_valor_sys /sys/fs/cgroup/memory/memory.usage_in_bytes)
  fi
  if eh_inteiro "$limite" && [ "$limite" -gt 0 ] && [ "$limite" -lt 1125899906842624 ]; then
    DIAG_CGROUP_LIMITE_KIB=$(( limite / 1024 ))
    eh_inteiro "$atual" && DIAG_CGROUP_ATUAL_KIB=$(( atual / 1024 ))
  fi
}
interpretar_overcommit() {
  case "$1" in
    0) printf 'heurístico' ;;
    1) printf 'sempre permite' ;;
    2) printf 'estrito' ;;
    *) printf 'desconhecido' ;;
  esac
}
interpretar_swappiness() {
  local v="$1"
  eh_inteiro "$v" || { printf ''; return; }
  if [ "$v" -le 10 ]; then printf 'baixo'
  elif [ "$v" -le 60 ]; then printf 'padrão típico'
  else printf 'alto'; fi
}

# --- Coleta: disco e inode ------------------------------------------------------
eh_fs_rede() {
  case "$1" in nfs|nfs4|cifs|smb3|fuse.sshfs|afs|ceph) return 0 ;; *) return 1 ;; esac
}
eh_fs_pseudo() {
  case "$1" in
    tmpfs|devtmpfs|squashfs|proc|sysfs|cgroup|cgroup2|devpts|mqueue|\
    debugfs|tracefs|securityfs|pstore|bpf|configfs|fusectl|autofs|\
    ramfs|hugetlbfs|efivarfs|binfmt_misc|nsfs|erofs|iso9660|udf) return 0 ;;
    *) return 1 ;;
  esac
}
coletar_disco() {
  local timeout_df=5
  [ "$MODO" = "completo" ] && timeout_df=8
  if ! tem_comando df; then
    registrar_indisponivel "disco" "comando df ausente"
    return
  fi
  # Inodes primeiro (mapa montagem -> % inode)
  declare -A inode_por_montagem=()
  local saida_inode linha
  saida_inode=$(rodar_timeout "$timeout_df" df -P -i 2>/dev/null)
  if [ -n "$saida_inode" ]; then
    while IFS= read -r linha; do
      local -a f=()
      # shellcheck disable=SC2206
      f=($linha)
      [ "${#f[@]}" -ge 6 ] || continue
      [ "${f[0]}" = "Filesystem" ] && continue
      local pct=${f[4]%\%} montagem="${f[*]:5}"
      eh_inteiro "$pct" && inode_por_montagem["$montagem"]="$pct"
    done <<EOF
$saida_inode
EOF
  fi

  local saida rc
  saida=$(rodar_timeout "$timeout_df" df -P -T -k); rc=$?
  local somente_locais=0
  if [ "$rc" -ne 0 ] || [ -z "$saida" ]; then
    # Possível NFS morto travando o df: tenta só filesystems locais
    saida=$(rodar_timeout "$timeout_df" df -P -T -k -l); rc=$?
    somente_locais=1
    if [ "$rc" -ne 0 ] || [ -z "$saida" ]; then
      registrar_indisponivel "disco" "df falhou ou estourou timeout (possível NFS inacessível)"
      # Último recurso: listar montagens de /proc/mounts sem tamanho
      local dev montagem tipo resto
      while read -r dev montagem tipo resto; do
        eh_fs_pseudo "$tipo" && continue
        montagem=${montagem//\\040/ }
        local rede=0; eh_fs_rede "$tipo" && rede=1
        DISCOS_LINHAS+=("$(printf '%s\t%s\t-1\t-1\t-1\t-1\t-1\t%s\t%s' \
          "$(sanitizar_campo "$montagem")" "$tipo" "$rede" "$(sanitizar_campo "$dev")")")
      done < /proc/mounts 2>/dev/null
      return
    fi
    registrar_indisponivel "disco_rede" "df completo estourou timeout; exibidos só discos locais (possível NFS inacessível)"
  fi

  declare -A montagem_vista=()
  while IFS= read -r linha; do
    local -a f=()
    # shellcheck disable=SC2206
    f=($linha)
    [ "${#f[@]}" -ge 7 ] || continue
    [ "${f[0]}" = "Filesystem" ] && continue
    local fs="${f[0]}" tipo="${f[1]}" total="${f[2]}" usado="${f[3]}" disp="${f[4]}"
    local uso=${f[5]%\%} montagem="${f[*]:6}"
    eh_fs_pseudo "$tipo" && continue
    if [ "$tipo" = "overlay" ] && [ "$montagem" != "/" ]; then continue; fi
    [ -n "${montagem_vista[$montagem]:-}" ] && continue
    montagem_vista[$montagem]=1
    eh_inteiro "$uso" || uso=-1
    local rede=0; eh_fs_rede "$tipo" && rede=1
    local inode_pct="${inode_por_montagem[$montagem]:--1}"
    DISCOS_LINHAS+=("$(printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s' \
      "$(sanitizar_campo "$montagem")" "$tipo" "$total" "$usado" "$disp" \
      "$uso" "$inode_pct" "$rede" "$(sanitizar_campo "$fs")")")
  done <<EOF
$saida
EOF

  if [ "$somente_locais" -eq 1 ]; then
    # Acrescenta montagens de rede sem tamanho (não tocar nelas: podem travar)
    local dev montagem tipo resto
    while read -r dev montagem tipo resto; do
      eh_fs_rede "$tipo" || continue
      montagem=${montagem//\\040/ }
      [ -n "${montagem_vista[$montagem]:-}" ] && continue
      montagem_vista[$montagem]=1
      DISCOS_LINHAS+=("$(printf '%s\t%s\t-1\t-1\t-1\t-1\t-1\t1\t%s' \
        "$(sanitizar_campo "$montagem")" "$tipo" "$(sanitizar_campo "$dev")")")
    done < /proc/mounts 2>/dev/null
  fi

  # Ordena por % de uso (desc); "/" continua visível por ser uma das linhas
  if [ "${#DISCOS_LINHAS[@]}" -gt 1 ]; then
    local ordenado
    ordenado=$(printf '%s\n' "${DISCOS_LINHAS[@]}" | sort -t "$(printf '\t')" -k6,6nr 2>/dev/null)
    DISCOS_LINHAS=()
    while IFS= read -r linha; do [ -n "$linha" ] && DISCOS_LINHAS+=("$linha"); done <<EOF
$ordenado
EOF
  fi
}

# Maiores diretórios (só --completo): profundidade 1, um filesystem, com teto
coletar_maiores_diretorios() {
  [ "$MODO" = "completo" ] || return 0
  if ! tem_comando du; then
    registrar_indisponivel "maiores_diretorios" "comando du ausente"
    return 0
  fi
  local -a alvos=()
  local alvo linha
  for alvo in /var/log /var/lib /opt /home /tmp /usr/local; do
    [ -d "$alvo" ] && alvos+=("$alvo")
  done
  # Diretórios-base das aplicações detectadas (logs do Fluig/WildFly etc.)
  local -a campos=()
  for linha in "${APPS_LINHAS[@]}"; do
    IFS="$(printf '\t')" read -r -a campos <<< "$linha"
    local base="${campos[16]:-}"
    if [ -n "$base" ] && [ "$base" != "-" ] && [ -d "$base" ] && [ "$base" != "/" ]; then
      alvos+=("$base")
    fi
  done

  local prazo=$(( $(agora_ms) + 15000 ))  # teto global da etapa: 15 s
  local -a resultados=()
  declare -A alvo_visto=()
  for alvo in "${alvos[@]}"; do
    [ -n "${alvo_visto[$alvo]:-}" ] && continue
    alvo_visto[$alvo]=1
    [ "$(agora_ms)" -ge "$prazo" ] && { registrar_indisponivel "maiores_diretorios" "teto de tempo da varredura atingido"; break; }
    local saida_du
    saida_du=$(rodar_timeout 5 du -x -d 1 -k "$alvo")
    [ -n "$saida_du" ] || continue
    while IFS= read -r linha; do
      local tamanho caminho
      tamanho=$(printf '%s' "$linha" | cut -f1)
      caminho=$(printf '%s' "$linha" | cut -f2-)
      eh_inteiro "$tamanho" || continue
      [ "$caminho" = "$alvo" ] && continue          # só subdiretórios
      [ "$tamanho" -ge 102400 ] || continue          # só acima de 100 MiB
      resultados+=("$(printf '%s\t%s' "$tamanho" "$(sanitizar_campo "$caminho")")")
    done <<EOF
$saida_du
EOF
  done
  if [ "${#resultados[@]}" -gt 0 ]; then
    local ordenado
    ordenado=$(printf '%s\n' "${resultados[@]}" | sort -t "$(printf '\t')" -k1,1nr 2>/dev/null | head -n 10)
    while IFS= read -r linha; do [ -n "$linha" ] && MAIORES_DIRS_LINHAS+=("$linha"); done <<EOF
$ordenado
EOF
  fi
}

# Arquivos apagados mas ainda abertos (só --completo): explica "df cheio,
# du não fecha". Varredura somente leitura de /proc/<pid>/fd com teto.
coletar_apagados_abertos() {
  [ "$MODO" = "completo" ] || return 0
  local prazo=$(( $(agora_ms) + 5000 ))
  local total_kib=0 qtd=0 examinados=0
  local fd destino tamanho
  for fd in /proc/[0-9]*/fd/*; do
    [ -L "$fd" ] || continue
    examinados=$(( examinados + 1 ))
    if [ $(( examinados % 500 )) -eq 0 ] && [ "$(agora_ms)" -ge "$prazo" ]; then
      registrar_indisponivel "apagados_abertos" "varredura interrompida por teto de tempo (valor parcial)"
      break
    fi
    destino=$(readlink "$fd" 2>/dev/null) || continue
    case "$destino" in
      *"(deleted)")
        tamanho=$(stat -c %s "$fd" 2>/dev/null)
        if eh_inteiro "$tamanho" && [ "$tamanho" -gt 0 ]; then
          total_kib=$(( total_kib + tamanho / 1024 ))
          qtd=$(( qtd + 1 ))
        fi
        ;;
    esac
  done
  APAGADOS_QTD="$qtd"; APAGADOS_KIB="$total_kib"
}

# --- Coleta: rede resumida -------------------------------------------------------
coletar_portas_por_pid() {
  tem_comando ss || return 0
  local saida linha
  saida=$(rodar_timeout 3 ss -tlnp)
  [ -n "$saida" ] || return 0
  while IFS= read -r linha; do
    case "$linha" in *pid=*) ;; *) continue ;; esac
    local -a f=()
    # shellcheck disable=SC2206
    f=($linha)
    [ "${#f[@]}" -ge 4 ] || continue
    local local_addr="${f[3]}" porta="${f[3]##*:}"
    eh_inteiro "$porta" || continue
    local resto="$linha" pid
    while case "$resto" in *pid=*) true ;; *) false ;; esac; do
      resto=${resto#*pid=}
      pid=${resto%%[!0-9]*}
      eh_inteiro "$pid" || break
      case ",${PORTAS_POR_PID[$pid]:-}," in
        *",$porta,"*) ;;
        *) PORTAS_POR_PID[$pid]="${PORTAS_POR_PID[$pid]:+${PORTAS_POR_PID[$pid]},}$porta" ;;
      esac
      resto=${resto#"$pid"}
    done
  done <<EOF
$saida
EOF
}

coletar_rede() {
  # IPs por interface (opcional)
  declare -A ip_por_iface=()
  if tem_comando ip; then
    local saida_ip linha
    saida_ip=$(rodar_timeout 3 ip -o -4 addr show)
    while IFS= read -r linha; do
      # ex.: 2: eth0    inet 192.168.0.10/24 brd ... scope global eth0
      local -a f=()
      # shellcheck disable=SC2206
      f=($linha)
      [ "${#f[@]}" -ge 4 ] || continue
      [ "${f[2]}" = "inet" ] || continue
      local iface="${f[1]}" ip="${f[3]%%/*}"
      [ -n "$iface" ] || continue   # QA: subscript vazio
      [ -z "${ip_por_iface[$iface]:-}" ] && ip_por_iface[$iface]="$ip"
    done <<EOF
$saida_ip
EOF
  fi

  # Contadores atuais de /proc/net/dev + taxas pela janela de amostragem
  local linha iface resto
  local -a f=()
  while IFS= read -r linha; do
    case "$linha" in *:*) ;; *) continue ;; esac
    iface=${linha%%:*}; iface=${iface// /}
    [ -n "$iface" ] || continue   # QA: idem amostrar_a
    [ "$iface" = "lo" ] && continue
    resto=${linha#*:}
    # shellcheck disable=SC2206
    f=($resto)
    [ "${#f[@]}" -ge 16 ] || continue
    local rx=${f[0]} tx=${f[8]} erros=$(( f[2] + f[10] )) drops=$(( f[3] + f[11] ))
    local estado ip rx_bps=-1 tx_bps=-1
    estado=$(ler_valor_sys "/sys/class/net/$iface/operstate")
    [ -z "$estado" ] && estado="desconhecido"
    ip="${ip_por_iface[$iface]:-}"
    [ "$ANONIMO" -eq 1 ] && [ -n "$ip" ] && ip="oculto"
    if [ -n "${NET_RX_A[$iface]:-}" ] && [ "$JANELA_MS" -gt 0 ]; then
      rx_bps=$(( (rx - NET_RX_A[$iface]) * 1000 / JANELA_MS ))
      tx_bps=$(( (tx - NET_TX_A[$iface]) * 1000 / JANELA_MS ))
      [ "$rx_bps" -lt 0 ] && rx_bps=0
      [ "$tx_bps" -lt 0 ] && tx_bps=0
    fi
    REDE_LINHAS+=("$(printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s' \
      "$iface" "$estado" "${ip:--}" "$rx" "$tx" "$erros" "$drops" "$rx_bps" "$tx_bps")")
  done < /proc/net/dev 2>/dev/null

  # Estados TCP via /proc/net/tcp{,6}: 01=ESTABLISHED 06=TIME_WAIT 0A=LISTEN
  local contagem
  contagem=$(cat /proc/net/tcp /proc/net/tcp6 2>/dev/null | awk '
    NR>1 && $4=="01" {e++} NR>1 && $4=="06" {t++} NR>1 && $4=="0A" {l++}
    END {print e+0, t+0, l+0}' 2>/dev/null)
  read -r DIAG_TCP_ESTAB DIAG_TCP_TIMEWAIT DIAG_TCP_LISTEN <<EOF
$contagem
EOF
  eh_inteiro "$DIAG_TCP_ESTAB" || DIAG_TCP_ESTAB=-1
  eh_inteiro "$DIAG_TCP_TIMEWAIT" || DIAG_TCP_TIMEWAIT=-1
  eh_inteiro "$DIAG_TCP_LISTEN" || DIAG_TCP_LISTEN=-1

  if awk '$2=="00000000" {achou=1} END {exit !achou}' /proc/net/route 2>/dev/null; then
    DIAG_GATEWAY=1
  else
    DIAG_GATEWAY=0
  fi
  if [ -r /etc/resolv.conf ]; then
    DIAG_NAMESERVERS=$(grep -c '^nameserver' /etc/resolv.conf 2>/dev/null)
    eh_inteiro "$DIAG_NAMESERVERS" || DIAG_NAMESERVERS=-1
  fi
}

# --- Coleta: processos e aplicações em destaque ---------------------------------
# Converte valor de heap JVM (512m, 4g, 1048576k, bytes) para KiB
heap_para_kib() {
  local numero="$1" unidade="$2"
  eh_inteiro "$numero" || { printf -- '-1'; return; }
  case "$unidade" in
    k|K) printf '%s' "$numero" ;;
    m|M) printf '%s' $(( numero * 1024 )) ;;
    g|G) printf '%s' $(( numero * 1048576 )) ;;
    *)   printf '%s' $(( numero / 1024 )) ;;
  esac
}
# Extrai -Xms/-Xmx/-XX:MaxMetaspaceSize etc. SEM exibir a cmdline completa
extrair_heap() {  # extrair_heap <cmdline> <padrao-sem-valor> -> KiB ou -1
  local cmdline="$1" padrao="$2"
  if [[ "$cmdline" =~ $padrao=?([0-9]+)([kKmMgG])?([[:space:]]|$) ]]; then
    heap_para_kib "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
  else
    printf -- '-1'
  fi
}
detectar_gc() {
  local cmdline="$1"
  case "$cmdline" in
    *UseG1GC*) printf 'G1GC' ;;
    *UseZGC*) printf 'ZGC' ;;
    *UseShenandoahGC*) printf 'Shenandoah' ;;
    *UseParallelGC*) printf 'ParallelGC' ;;
    *UseConcMarkSweepGC*) printf 'CMS' ;;
    *UseSerialGC*) printf 'SerialGC' ;;
    *) printf -- '-' ;;
  esac
}
extrair_base_dir() {
  local cmdline="$1" base=""
  if [[ "$cmdline" =~ -Djboss\.server\.base\.dir=([^[:space:]]+) ]]; then
    base="${BASH_REMATCH[1]}"
  elif [[ "$cmdline" =~ -Djboss\.home\.dir=([^[:space:]]+) ]]; then
    base="${BASH_REMATCH[1]}"
  fi
  # Nunca exibir caminho que pareça conter segredo
  case "$(minusculas "$base")" in
    *password*|*senha*|*token*|*secret*) base="" ;;
  esac
  [ "$ANONIMO" -eq 1 ] && [ -n "$base" ] && base="oculto"
  [ -z "$base" ] && base="-"
  sanitizar_campo "$base"
}

coletar_processos_e_aplicacoes() {
  coletar_portas_por_pid
  local limite_top=8
  [ "$MODO" = "completo" ] && limite_top=15
  local -a linhas_cpu=() linhas_mem=()
  local d pid conteudo rest comm
  local -a campos=()

  for d in /proc/[0-9]*; do
    [ -r "$d/stat" ] || continue
    pid=${d#/proc/}
    conteudo=$(cat "$d/stat" 2>/dev/null) || continue
    rest=${conteudo##*) }
    # shellcheck disable=SC2206
    campos=($rest)
    [ "${#campos[@]}" -ge 22 ] || continue
    local estado="${campos[0]}" ticks=$(( campos[11] + campos[12] ))
    local threads="${campos[17]}" starttime="${campos[19]}" rss_paginas="${campos[21]}"
    DIAG_PROC_TOTAL=$(( DIAG_PROC_TOTAL + 1 ))
    [ "$estado" = "D" ] && DIAG_PROC_D=$(( DIAG_PROC_D + 1 ))
    [ "$estado" = "Z" ] && DIAG_PROC_Z=$(( DIAG_PROC_Z + 1 ))

    comm=$(cat "$d/comm" 2>/dev/null)
    [ -z "$comm" ] && comm="?"
    comm=$(sanitizar_campo "$comm")

    # UID e RSS via /proc/<pid>/status
    local uid="" rss_kib=-1 chave valor resto_status
    if [ -r "$d/status" ]; then
      while read -r chave valor resto_status; do
        case "$chave" in
          Uid:) uid="$valor" ;;
          VmRSS:) rss_kib="$valor" ;;
        esac
        [ -n "$uid" ] && [ "$rss_kib" -ge 0 ] && break
      done < "$d/status" 2>/dev/null
    fi
    if ! eh_inteiro "$rss_kib" || [ "$rss_kib" -lt 0 ]; then
      if eh_inteiro "$rss_paginas" && [ "$rss_paginas" -gt 0 ]; then
        rss_kib=$(( rss_paginas * PAGE_SIZE / 1024 ))
      else
        rss_kib=0
      fi
    fi
    local usuario="?"
    eh_inteiro "$uid" && usuario=$(usuario_por_uid "$uid")
    usuario=$(usuario_exibicao "$usuario")

    # Tempo de vida do processo a partir do starttime
    local etime=-1
    if [ "$DIAG_UPTIME_SEG" -ge 0 ] && eh_inteiro "$starttime" && [ "$CLK_TCK" -gt 0 ]; then
      etime=$(( DIAG_UPTIME_SEG - starttime / CLK_TCK ))
      [ "$etime" -lt 0 ] && etime=0
    fi

    # CPU agora: delta de ticks na janela (% de 1 núcleo, em décimos)
    local cpu_d=-1 anterior="${PROC_TICKS_A[$pid]:-}"
    if [ -n "$anterior" ] && [ "${anterior#*:}" = "$starttime" ] && [ "$JANELA_MS" -gt 0 ]; then
      local delta_ticks=$(( ticks - ${anterior%%:*} ))
      [ "$delta_ticks" -lt 0 ] && delta_ticks=0
      cpu_d=$(( delta_ticks * 1000000 / (CLK_TCK * JANELA_MS) ))
    fi

    linhas_cpu+=("$(printf '%s\t%s\t%s\t%s\t%s\t%s\t%s' \
      "$cpu_d" "$pid" "$comm" "$usuario" "$rss_kib" "$etime" "$estado")")
    local pct_ram_d=-1
    [ "$DIAG_MEM_TOTAL_KIB" -gt 0 ] && pct_ram_d=$(pct_decimos "$rss_kib" "$DIAG_MEM_TOTAL_KIB")
    linhas_mem+=("$(printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s' \
      "$rss_kib" "$pid" "$comm" "$usuario" "$cpu_d" "$etime" "$estado" "$pct_ram_d")")

    # --- Destaque: Fluig / WildFly / JVM / Protheus / banco local ---
    local comm_min
    comm_min=$(minusculas "$comm")
    local candidato=0
    case "$comm_min" in
      java|appserver*|appsrv*|protheus*|fluig*|postgres|mysqld|mariadbd|ora_*) candidato=1 ;;
    esac
    [ "$candidato" -eq 1 ] || continue

    local cmdline=""
    if [ -r "$d/cmdline" ]; then
      cmdline=$(tr '\0' ' ' < "$d/cmdline" 2>/dev/null)
    fi
    local cmd_min
    cmd_min=$(minusculas "$cmdline")
    local tipo="" rotulo=""
    case "$cmd_min" in
      *fluig*) tipo="fluig"; rotulo="Fluig (WildFly)" ;;
    esac
    if [ -z "$tipo" ]; then
      case "$cmd_min" in
        *wildfly*|*jboss*|*org.jboss*) tipo="wildfly"; rotulo="WildFly/JBoss" ;;
      esac
    fi
    if [ -z "$tipo" ]; then
      case "$comm_min:$cmd_min" in
        appserver*:*|appsrv*:*|protheus*:*|*:*protheus*|*:*appsrvlinux*)
          tipo="protheus"; rotulo="Protheus (appserver)" ;;
      esac
    fi
    if [ -z "$tipo" ] && [ "$comm_min" = "java" ]; then
      # Ferramenta Java passageira (jps, instalador) não é aplicação
      case "$cmd_min" in
        *jps*|*jcmd*|*jstat*|*jstack*) tipo="" ;;
        *) tipo="jvm"; rotulo="JVM (Java)" ;;
      esac
    fi
    if [ -z "$tipo" ]; then
      case "$comm_min" in
        postgres) tipo="banco"; rotulo="PostgreSQL" ;;
        mysqld|mariadbd) tipo="banco"; rotulo="MySQL/MariaDB" ;;
        ora_*) tipo="banco"; rotulo="Oracle" ;;
      esac
    fi
    [ -n "$tipo" ] || continue

    local xms=-1 xmx=-1 metaspace=-1 gc="-" base="-"
    case "$tipo" in
      fluig|wildfly|jvm)
        xms=$(extrair_heap "$cmdline" '-Xms')
        xmx=$(extrair_heap "$cmdline" '-Xmx')
        metaspace=$(extrair_heap "$cmdline" '-XX:MaxMetaspaceSize')
        gc=$(detectar_gc "$cmdline")
        base=$(extrair_base_dir "$cmdline")
        ;;
    esac

    # FDs abertos x limite do processo (somente leitura)
    local fds=-1 fd_limite=-1
    if [ -d "$d/fd" ] && [ -r "$d/fd" ]; then
      local -a lista_fd=( "$d"/fd/* )
      if [ -e "${lista_fd[0]:-}" ] || [ -L "${lista_fd[0]:-}" ]; then
        fds="${#lista_fd[@]}"
      else
        fds=0
      fi
    fi
    if [ -r "$d/limits" ]; then
      fd_limite=$(awk '$1=="Max" && $2=="open" && $3=="files" {print $4; exit}' "$d/limits" 2>/dev/null)
      eh_inteiro "$fd_limite" || fd_limite=-1
    fi

    APPS_LINHAS+=("$(printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s' \
      "$tipo" "$rotulo" "$pid" "$usuario" "$etime" "$cpu_d" "$rss_kib" \
      "$threads" "$estado" "$xms" "$xmx" "$metaspace" "$gc" "$fds" \
      "$fd_limite" "${PORTAS_POR_PID[$pid]:--}" "$base")")
  done

  local ordenado linha
  if [ "${#linhas_cpu[@]}" -gt 0 ]; then
    ordenado=$(printf '%s\n' "${linhas_cpu[@]}" | sort -t "$(printf '\t')" -k1,1nr 2>/dev/null | head -n "$limite_top")
    while IFS= read -r linha; do [ -n "$linha" ] && TOP_CPU_LINHAS+=("$linha"); done <<EOF
$ordenado
EOF
    ordenado=$(printf '%s\n' "${linhas_mem[@]}" | sort -t "$(printf '\t')" -k1,1nr 2>/dev/null | head -n "$limite_top")
    while IFS= read -r linha; do [ -n "$linha" ] && TOP_MEM_LINHAS+=("$linha"); done <<EOF
$ordenado
EOF
  fi
  if [ "${#APPS_LINHAS[@]}" -gt 1 ]; then
    ordenado=$(printf '%s\n' "${APPS_LINHAS[@]}" | sort -t "$(printf '\t')" -k7,7nr 2>/dev/null)
    APPS_LINHAS=()
    while IFS= read -r linha; do [ -n "$linha" ] && APPS_LINHAS+=("$linha"); done <<EOF
$ordenado
EOF
  fi
}

# --- Coleta: serviços, OOM, usuários, limites, NTP -------------------------------
coletar_servicos() {
  local pid1=""
  pid1=$(cat /proc/1/comm 2>/dev/null)
  if [ "$pid1" != "systemd" ]; then
    DIAG_SERVICOS_STATUS="nao_aplicavel"
    return
  fi
  if ! tem_comando systemctl; then
    DIAG_SERVICOS_STATUS="indisponivel"
    registrar_indisponivel "servicos" "systemctl ausente"
    return
  fi
  local saida rc linha
  saida=$(rodar_timeout 5 systemctl --failed --no-legend --no-pager); rc=$?
  if [ "$rc" -ne 0 ] && [ -z "$saida" ]; then
    DIAG_SERVICOS_STATUS="indisponivel"
    registrar_indisponivel "servicos" "systemctl --failed falhou ou estourou timeout"
    return
  fi
  DIAG_SERVICOS_STATUS="ok"
  while IFS= read -r linha; do
    [ -n "$linha" ] || continue
    linha=${linha#● }            # remove o marcador opcional do systemctl
    linha=$(printf '%s' "$linha" | sed 's/^ *//')
    local unidade descricao
    unidade=$(printf '%s' "$linha" | awk '{print $1}' 2>/dev/null)
    descricao=$(printf '%s' "$linha" | cut -d' ' -f5-)
    [ -n "$unidade" ] || continue
    SERVICOS_FALHOS_LINHAS+=("$(printf '%s\t%s' \
      "$(sanitizar_campo "$unidade")" "$(sanitizar_campo "$(truncar "$descricao" 60)")")")
  done <<EOF
$saida
EOF
}

# Conta eventos de OOM numa janela; imprime "qtd ultimo_iso_ou_vazio"
contar_oom_journal() {  # janela ex.: "-24 hours"
  local janela="$1" timeout_seg="$2" saida rc
  # Aqui o stderr importa (distinguir "sem permissão" de "sem OOM"),
  # por isso não usa rodar_timeout, que descarta o stderr.
  if tem_comando timeout; then
    saida=$(timeout -k 1 "$timeout_seg" journalctl -k --since "$janela" --no-pager -o short-iso 2>&1); rc=$?
  else
    saida=$(journalctl -k --since "$janela" --no-pager -o short-iso 2>&1); rc=$?
  fi
  case "$saida" in
    *"not seeing messages"*|*"Permission denied"*|*"No journal files"*)
      printf -- '-1 '; return ;;
  esac
  if [ "$rc" -ne 0 ] && [ -z "$saida" ]; then printf -- '-1 '; return; fi
  local qtd ultimo
  qtd=$(printf '%s\n' "$saida" | grep -ci 'killed process')
  if [ "$qtd" -eq 0 ]; then
    qtd=$(printf '%s\n' "$saida" | grep -ci 'out of memory')
  fi
  ultimo=$(printf '%s\n' "$saida" | grep -iE 'killed process|out of memory' | tail -n 1 | cut -d' ' -f1)
  printf '%s %s' "$qtd" "$ultimo"
}
coletar_oom() {
  local timeout_seg=2
  [ "$MODO" = "completo" ] && timeout_seg=5
  if tem_comando journalctl; then
    local resultado
    resultado=$(contar_oom_journal "-24 hours" "$timeout_seg")
    DIAG_OOM_24H=${resultado%% *}
    DIAG_OOM_ULTIMO=${resultado#* }
    [ "$DIAG_OOM_ULTIMO" = "$resultado" ] && DIAG_OOM_ULTIMO=""
    if [ "$MODO" = "completo" ] && [ "$DIAG_OOM_24H" -ge 0 ]; then
      resultado=$(contar_oom_journal "-7 days" "$timeout_seg")
      DIAG_OOM_7D=${resultado%% *}
      if [ -z "$DIAG_OOM_ULTIMO" ]; then
        DIAG_OOM_ULTIMO=${resultado#* }
        [ "$DIAG_OOM_ULTIMO" = "$resultado" ] && DIAG_OOM_ULTIMO=""
      fi
    fi
    if [ "$DIAG_OOM_24H" -ge 0 ]; then return; fi
  fi
  # Fallback: dmesg (pode exigir root) — sem data confiável
  if tem_comando dmesg; then
    local saida qtd
    saida=$(rodar_timeout "$timeout_seg" dmesg)
    if [ -n "$saida" ]; then
      qtd=$(printf '%s\n' "$saida" | grep -ciE 'killed process|out of memory')
      DIAG_OOM_24H=-1; DIAG_OOM_7D="$qtd"
      [ "$qtd" -gt 0 ] && registrar_nota "OOM encontrado no dmesg sem data confiável; conferir horário no journal/log."
      return
    fi
  fi
  # Fallback: logs legíveis (só o fim do arquivo, para não varrer log gigante)
  local log
  for log in /var/log/messages /var/log/syslog /var/log/kern.log; do
    if [ -r "$log" ]; then
      local qtd
      qtd=$(tail -n 5000 "$log" 2>/dev/null | grep -ciE 'killed process|out of memory')
      DIAG_OOM_7D="$qtd"
      return
    fi
  done
  registrar_indisponivel "oom" "sem permissão para journal/dmesg/logs (rode com root ou grupo systemd-journal)"
}

coletar_usuarios_limites() {
  if tem_comando who; then
    local saida
    saida=$(rodar_timeout 3 who)
    if [ -n "$saida" ]; then
      DIAG_SESSOES=$(printf '%s\n' "$saida" | grep -c .)
      if [ "$ANONIMO" -eq 1 ]; then
        DIAG_USUARIOS_LOGADOS="oculto"
      else
        DIAG_USUARIOS_LOGADOS=$(printf '%s\n' "$saida" | awk '{print $1}' 2>/dev/null | sort -u | tr '\n' ',' | sed 's/,$//;s/,/, /g')
      fi
    else
      DIAG_SESSOES=0; DIAG_USUARIOS_LOGADOS=""
    fi
  fi
  DIAG_ULIMIT_N=$(ulimit -n 2>/dev/null)
  DIAG_ULIMIT_U=$(ulimit -u 2>/dev/null)
  if tem_comando timedatectl; then
    DIAG_NTP=$(rodar_timeout 2 timedatectl show -p NTPSynchronized --value)
    case "$DIAG_NTP" in yes|no) ;; *) DIAG_NTP="" ;; esac
  fi
}

# --- Coleta: configurações do Fluig (domain.xml) --------------------------------
# Somente leitura e por LISTA BRANCA: o parser abaixo (awk POSIX, já usado
# no restante do script; sem Python/jq/xmllint) tokeniza o XML e só emite
# campos permitidos e validados (números, booleanos, enums e nomes
# genéricos conhecidos). Senha, usuário, URL de conexão, propriedades,
# classes, SQL de validação, caminhos internos e qualquer trecho bruto do
# XML são descartados dentro do parser e nunca chegam ao Bash, ao terminal
# ou ao JSON. Nome de datasource/JNDI só aparece se for genérico conhecido
# (ex.: FluigDS); na dúvida, é omitido e só a presença/tipo são indicados.
# Arquivo ausente/ilegível/inválido vira ressalva na própria seção, sem
# piorar o semáforo e sem inventar valor.

fluig_campo_seguro() {  # defesa em profundidade sobre a saída do parser
  [ "$1" = "-" ] && return 0
  [ "${#1}" -le 64 ] || return 1
  if [[ "$1" =~ ^-?[0-9]+$ ]]; then
    # Número com dígitos demais é config malformada: fora, para não
    # estourar a aritmética do Bash na apresentação.
    [ "${#1}" -le 15 ]
    return
  fi
  [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9\ _./:-]*$ ]]
}
fluig_numero_seguro() {
  [ "$1" = "-" ] && return 0
  [[ "$1" =~ ^-?[0-9]{1,15}$ ]]
}

coletar_fluig_domain_xml() {
  local padrao="/app/fluig/appserver/domain/configuration/domain.xml"
  local candidato="" origem="" i linha
  local -a cand_caminhos=() cand_origens=() c=()

  if [ -n "${DIAG_FLUIG_DOMAIN_XML:-}" ]; then
    # Override explícito de quem roda (útil p/ teste e instalação fora do
    # padrão). Só o caminho vem da variável — nenhum segredo é aceito por
    # argumento/ambiente, e a lista branca vale igual para qualquer arquivo.
    candidato="$DIAG_FLUIG_DOMAIN_XML"; origem="variavel_ambiente"
    DIAG_FLUIG_TENTADO="$(sanitizar_campo "$candidato")"
  else
    cand_caminhos+=("$padrao"); cand_origens+=("padrao")
    # JBOSS_HOME, se absoluto e sem "..": caminho equivalente padrão.
    if [ -n "${JBOSS_HOME:-}" ]; then
      case "$JBOSS_HOME" in
        /*)
          case "/$JBOSS_HOME/" in
            */../*) ;;
            *) cand_caminhos+=("${JBOSS_HOME%/}/domain/configuration/domain.xml")
               cand_origens+=("jboss_home") ;;
          esac ;;
      esac
    fi
    # Derivado do processo Fluig/WildFly em execução (diretório-base já
    # extraído sem segredo; no --anonimo ele vem oculto e é ignorado).
    for linha in "${APPS_LINHAS[@]}"; do
      IFS="$(printf '\t')" read -r -a c <<< "$linha"
      case "${c[0]}" in fluig|wildfly) ;; *) continue ;; esac
      case "${c[16]}" in
        */appserver)
          cand_caminhos+=("${c[16]}/domain/configuration/domain.xml")
          cand_origens+=("processo") ;;
        */domain/servers/*)
          cand_caminhos+=("${c[16]%%/servers/*}/configuration/domain.xml")
          cand_origens+=("processo") ;;
        */standalone)
          cand_caminhos+=("${c[16]%/standalone}/domain/configuration/domain.xml")
          cand_origens+=("processo") ;;
        */domain)
          cand_caminhos+=("${c[16]}/configuration/domain.xml")
          cand_origens+=("processo") ;;
      esac
    done
    # Equivalentes conhecidos em raízes comuns de instalação. Sem find,
    # sem varredura do disco: só estes caminhos exatos são testados.
    local equiv
    for equiv in \
      /opt/fluig/appserver/domain/configuration/domain.xml \
      /app/fluig/domain/configuration/domain.xml \
      /opt/fluig/domain/configuration/domain.xml \
      /usr/local/fluig/appserver/domain/configuration/domain.xml \
      /home/fluig/appserver/domain/configuration/domain.xml \
      /opt/wildfly/domain/configuration/domain.xml \
      /app/wildfly/domain/configuration/domain.xml \
      /opt/jboss/domain/configuration/domain.xml; do
      cand_caminhos+=("$equiv"); cand_origens+=("descoberto")
    done
    for i in "${!cand_caminhos[@]}"; do
      if [ -e "${cand_caminhos[$i]}" ] || [ -L "${cand_caminhos[$i]}" ]; then
        candidato="${cand_caminhos[$i]}"; origem="${cand_origens[$i]}"
        break
      fi
    done
    if [ -z "$candidato" ]; then
      DIAG_FLUIG_STATUS="ausente"; DIAG_FLUIG_ORIGEM=""
      DIAG_FLUIG_RESSALVA="Arquivo não encontrado no caminho padrão nem nos equivalentes conhecidos (sem varredura do disco)."
      return 0
    fi
  fi

  DIAG_FLUIG_ORIGEM="$origem"
  if [ ! -e "$candidato" ] && [ ! -L "$candidato" ]; then
    DIAG_FLUIG_STATUS="ausente"
    DIAG_FLUIG_RESSALVA="Arquivo não encontrado no caminho informado em DIAG_FLUIG_DOMAIN_XML."
    return 0
  fi
  DIAG_FLUIG_CAMINHO="$candidato"
  if [ ! -f "$candidato" ]; then
    # Não abrir FIFO/dispositivo/diretório: poderia travar a coleta.
    DIAG_FLUIG_STATUS="ilegivel"; DIAG_FLUIG_MOTIVO="nao_regular"
    DIAG_FLUIG_RESSALVA="O caminho localizado não é um arquivo regular; nada foi lido."
    return 0
  fi
  if [ ! -r "$candidato" ]; then
    DIAG_FLUIG_STATUS="ilegivel"; DIAG_FLUIG_MOTIVO="sem_permissao"
    DIAG_FLUIG_RESSALVA="Arquivo localizado, mas sem permissão de leitura para este usuário."
    return 0
  fi
  local tamanho=""
  tamanho=$(stat -c %s "$candidato" 2>/dev/null)
  eh_inteiro "$tamanho" || tamanho=""
  if [ -n "$tamanho" ] && [ "$tamanho" -gt 8388608 ]; then
    DIAG_FLUIG_STATUS="invalido"; DIAG_FLUIG_MOTIVO="arquivo_muito_grande"
    DIAG_FLUIG_RESSALVA="Arquivo maior que o limite de leitura segura (8 MiB); nenhum valor foi aproveitado."
    return 0
  fi
  if ! tem_comando awk; then
    DIAG_FLUIG_STATUS="indisponivel"; DIAG_FLUIG_MOTIVO="awk_ausente"
    DIAG_FLUIG_RESSALVA="Parser awk indisponível neste servidor; configurações não lidas."
    return 0
  fi

  local programa
  programa=$(cat <<'AWK'
function is_ws(c) { return (c == " " || c == TAB || c == CR || c == LF) }
function trim(s,   a, b) {
  a = 1; b = length(s)
  while (a <= b && is_ws(substr(s, a, 1))) a++
  while (b >= a && is_ws(substr(s, b, 1))) b--
  if (b < a) return ""
  return substr(s, a, b - a + 1)
}
function ltrim(s,   a) {
  a = 1
  while (a <= length(s) && is_ws(substr(s, a, 1))) a++
  return substr(s, a)
}
function decode_entities(s,   out, i, c, semi, ent, code, j, ch, hexd) {
  out = ""; i = 1
  while (i <= length(s)) {
    c = substr(s, i, 1)
    if (c != "&") { out = out c; i++; continue }
    semi = index(substr(s, i, 14), ";")
    if (semi == 0) return "\001"
    ent = substr(s, i + 1, semi - 2)
    if (ent == "amp") out = out "&"
    else if (ent == "lt") out = out "<"
    else if (ent == "gt") out = out ">"
    else if (ent == "quot") out = out "\""
    else if (ent == "apos") out = out "\047"
    else if (substr(ent, 1, 1) == "#") {
      code = 0
      if (substr(ent, 2, 1) == "x" || substr(ent, 2, 1) == "X") {
        if (length(ent) < 3) return "\001"
        for (j = 3; j <= length(ent); j++) {
          ch = tolower(substr(ent, j, 1))
          hexd = index("0123456789abcdef", ch)
          if (hexd == 0) return "\001"
          code = code * 16 + (hexd - 1)
          if (code > 126) return "\001"
        }
      } else {
        if (length(ent) < 2) return "\001"
        for (j = 2; j <= length(ent); j++) {
          ch = substr(ent, j, 1)
          if (ch < "0" || ch > "9") return "\001"
          code = code * 10 + (ch + 0)
          if (code > 126) return "\001"
        }
      }
      if (code < 32) return "\001"
      out = out sprintf("%c", code)
    } else return "\001"
    i = i + semi
  }
  return out
}
function expr_default(s,   t, inner, colon, vezes) {
  # Expressao WildFly ${nome:padrao}: so o padrao numerico/enum e usado,
  # e ele ainda passa pela validacao do campo. Sem padrao, campo ausente.
  t = trim(s); vezes = 0
  while (substr(t, 1, 2) == "${" && substr(t, length(t), 1) == "}" && vezes < 3) {
    inner = substr(t, 3, length(t) - 3)
    colon = index(inner, ":")
    if (colon == 0) return "\001"
    t = trim(substr(inner, colon + 1)); vezes++
  }
  if (index(t, "${") > 0) return "\001"
  return t
}
function num_val(s, allow_neg,   v, neg, i, c) {
  if (s == "\002") return ""
  v = decode_entities(s); if (v == "\001") return ""
  v = expr_default(v); if (v == "\001") return ""
  v = trim(v); neg = 0
  if (substr(v, 1, 1) == "+") v = substr(v, 2)
  else if (substr(v, 1, 1) == "-") { neg = 1; v = substr(v, 2) }
  if (v == "" || length(v) > 12) return ""
  for (i = 1; i <= length(v); i++) {
    c = substr(v, i, 1)
    if (c < "0" || c > "9") return ""
  }
  while (length(v) > 1 && substr(v, 1, 1) == "0") v = substr(v, 2)
  if (neg) {
    if (v == "0") return "0"
    if (allow_neg && v == "1") return "-1"
    return ""
  }
  return v
}
function bool_val(s,   v) {
  if (s == "\002") return ""
  v = decode_entities(s); if (v == "\001") return ""
  v = tolower(trim(expr_default(v)))
  if (v == "true" || v == "1") return "1"
  if (v == "false" || v == "0") return "0"
  return ""
}
function size_kib(s,   v, i, c, digitos, unidade, mult, resultado) {
  if (s == "\002") return ""
  v = decode_entities(s); if (v == "\001") return ""
  v = trim(expr_default(v)); if (v == "\001" || v == "") return ""
  i = 1; digitos = ""
  while (i <= length(v)) {
    c = substr(v, i, 1)
    if (c >= "0" && c <= "9") { digitos = digitos c; i++ } else break
  }
  if (digitos == "" || length(digitos) > 12) return ""
  unidade = tolower(substr(v, i))
  if (unidade == "") mult = 1 / 1024
  else if (unidade == "k" || unidade == "kb") mult = 1
  else if (unidade == "m" || unidade == "mb") mult = 1024
  else if (unidade == "g" || unidade == "gb") mult = 1048576
  else return ""
  resultado = (digitos + 0) * mult
  # Teto de sanidade (1 PiB em KiB): acima disso é config malformada e o
  # campo vira ausente, em vez de número impreciso/negativo na tela.
  if (resultado > 1099511627776) return ""
  return sprintf("%.0f", resultado)
}
function enum_val(s, lista,   v) {
  if (s == "\002") return ""
  v = trim(decode_entities(s)); if (v == "\001") return ""
  v = trim(expr_default(v)); if (v == "\001") return ""
  if (index(" " lista " ", " " v " ") > 0) return v
  return ""
}
function driver_val(s,   v) {
  if (s == "\002") return ""
  v = tolower(trim(decode_entities(s)))
  if (v == "postgres" || v == "postgresql") return "PostgreSQL"
  if (v == "mysql") return "MySQL"
  if (v == "mariadb") return "MariaDB"
  if (v == "oracle") return "Oracle"
  if (v == "sqlserver" || v == "mssql" || v == "microsoftsqlserver") return "SQL Server"
  if (v == "h2") return "H2"
  if (v == "db2") return "DB2"
  if (v == "sybase") return "Sybase"
  if (v == "firebird") return "Firebird"
  if (v == "derby") return "Derby"
  if (v == "hsqldb") return "HSQLDB"
  if (v == "informix") return "Informix"
  return ""
}
function base_ok(b, lista,   t, ndig, c) {
  if (index(" " lista " ", " " b " ") > 0) return 1
  t = b; ndig = 0
  while (length(t) > 0) {
    c = substr(t, length(t), 1)
    if (c >= "0" && c <= "9") { t = substr(t, 1, length(t) - 1); ndig++ } else break
  }
  if (ndig == 0 || ndig > 2 || t == "") return 0
  c = substr(t, length(t), 1)
  if (c == "_" || c == "-") t = substr(t, 1, length(t) - 1)
  return index(" " lista " ", " " t " ") > 0
}
function nome_generico(s, kind,   v, lv, base, lista, i, c) {
  # So nome generico conhecido sai do parser; qualquer outro vira "".
  if (s == "\002") return ""
  v = trim(decode_entities(s))
  if (v == "\001" || v == "" || length(v) > 64) return ""
  for (i = 1; i <= length(v); i++) {
    c = substr(v, i, 1)
    if (!((c >= "a" && c <= "z") || (c >= "A" && c <= "Z") || \
          (c >= "0" && c <= "9") || c == "_" || c == "-" || c == "." || \
          c == "/" || c == ":")) return ""
  }
  lv = tolower(v); base = lv
  if (kind == "ds") {
    lista = "fluigds fluig appds applicationds mainds defaultds exampleds datasource ds bancods appdatabase"
  } else if (kind == "jndi") {
    lista = "fluigds fluig appds applicationds mainds defaultds exampleds datasource ds bancods appdatabase"
    while (1) {
      if (substr(base, 1, 23) == "java:jboss/datasources/") base = substr(base, 24)
      else if (substr(base, 1, 11) == "java:jboss/") base = substr(base, 12)
      else if (substr(base, 1, 6) == "java:/") base = substr(base, 7)
      else if (substr(base, 1, 5) == "jdbc/") base = substr(base, 6)
      else break
    }
  } else if (kind == "perfil") lista = "default full full-ha ha standalone"
  else if (kind == "grupo") lista = "main-server-group other-server-group default-server-group server-group main other"
  else if (kind == "servidor") lista = "default-server server default"
  else if (kind == "listener") lista = "default default-ssl http https ajp listener http-listener https-listener ajp-listener"
  else if (kind == "servlet") lista = "default container servlet-container"
  else if (kind == "socket") lista = "http https ajp"
  else lista = "default default-worker worker buffer-pool default-buffer-pool slsb-strict-max-pool mdb-strict-max-pool long-running short-running jvm thread-pool default-thread-pool ejb"
  if (kind == "socket") {
    return (index(" " lista " ", " " base " ") > 0) ? v : ""
  }
  return base_ok(base, lista) ? v : ""
}
function tempo_ms(valor, unidade,   v, u, mult) {
  v = num_val(valor, 0); if (v == "") return ""
  if (unidade == "\002") return ""
  u = toupper(trim(decode_entities(unidade)))
  if (u == "MILLISECONDS") mult = 1
  else if (u == "SECONDS") mult = 1000
  else if (u == "MINUTES") mult = 60000
  else if (u == "HOURS") mult = 3600000
  else if (u == "DAYS") mult = 86400000
  else return ""
  # Mesmo teto dos demais números (12 dígitos): tempo maior é malformado.
  if ((v + 0) * mult > 999999999999) return ""
  return sprintf("%.0f", (v + 0) * mult)
}
function valid_name(s,   i, c) {
  if (s == "") return 0
  c = substr(s, 1, 1)
  if (!((c >= "a" && c <= "z") || (c >= "A" && c <= "Z") || c == "_")) return 0
  for (i = 2; i <= length(s); i++) {
    c = substr(s, i, 1)
    if (!((c >= "a" && c <= "z") || (c >= "A" && c <= "Z") || \
          (c >= "0" && c <= "9") || c == "_" || c == "-" || c == ".")) return 0
  }
  return 1
}
function local_name(raw,   colon, prefixo, resto) {
  colon = index(raw, ":")
  if (colon > 0) {
    prefixo = substr(raw, 1, colon - 1)
    resto = substr(raw, colon + 1)
    if (!valid_name(prefixo) || index(resto, ":") > 0) return ""
    return valid_name(resto) ? resto : ""
  }
  return valid_name(raw) ? raw : ""
}
function get_attr(nome,   i, achados, valor) {
  achados = 0; valor = ""
  for (i = 1; i <= attr_n; i++) {
    if (local_name(attr_nomes[i]) == nome) { achados++; valor = attr_vals[i] }
  }
  if (achados == 0) return "\002"
  if (achados > 1) return "\001"
  return valor
}
function traco(v) { return (v == "") ? "-" : v }
function add_rec(s) { rec_n++; rec[rec_n] = s }
function assign_capture(alvo, texto) {
  # Primeiro valor valido vence; duplicado posterior e ignorado.
  if (alvo == "ds_driver" && ds_driver == "") ds_driver = driver_val(texto)
  else if (alvo == "ds_isolamento" && ds_isolamento == "") ds_isolamento = enum_val(texto, "TRANSACTION_READ_UNCOMMITTED TRANSACTION_READ_COMMITTED TRANSACTION_REPEATABLE_READ TRANSACTION_SERIALIZABLE TRANSACTION_NONE")
  else if (alvo == "pool_min" && ds_pool_min == "") ds_pool_min = num_val(texto, 0)
  else if (alvo == "pool_max" && ds_pool_max == "") ds_pool_max = num_val(texto, 0)
  else if (alvo == "pool_inicial" && ds_pool_inicial == "") ds_pool_inicial = num_val(texto, 0)
  else if (alvo == "prefill" && ds_prefill == "") ds_prefill = bool_val(texto)
  else if (alvo == "strict_min" && ds_strict_min == "") ds_strict_min = bool_val(texto)
  else if (alvo == "flush" && ds_flush == "") ds_flush = enum_val(texto, "FailingConnectionOnly InvalidIdleConnections Graceful EntirePool Kill IdleConnections")
  else if (alvo == "bloqueio_ms" && ds_bloqueio_ms == "") ds_bloqueio_ms = num_val(texto, 0)
  else if (alvo == "ocioso_min" && ds_ocioso_min == "") ds_ocioso_min = num_val(texto, 0)
  else if (alvo == "query_seg" && ds_query_seg == "") ds_query_seg = num_val(texto, 0)
  else if (alvo == "retry" && ds_retry == "") ds_retry = num_val(texto, 0)
  else if (alvo == "retry_espera_ms" && ds_retry_espera_ms == "") ds_retry_espera_ms = num_val(texto, 0)
  else if (alvo == "xa_timeout_seg" && ds_xa_timeout_seg == "") ds_xa_timeout_seg = num_val(texto, 0)
  else if (alvo == "validacao_bg" && ds_validacao_bg == "") ds_validacao_bg = bool_val(texto)
  else if (alvo == "validacao_bg_ms" && ds_validacao_bg_ms == "") ds_validacao_bg_ms = num_val(texto, 0)
  else if (alvo == "validacao_match" && ds_validacao_match == "") ds_validacao_match = bool_val(texto)
  else if (alvo == "fast_fail" && ds_fast_fail == "") ds_fast_fail = bool_val(texto)
  else if (alvo == "stmt_cache" && ds_stmt_cache == "") ds_stmt_cache = num_val(texto, 0)
  else if (alvo == "stmt_share" && ds_stmt_share == "") ds_stmt_share = bool_val(texto)
  else if (alvo == "stmt_track" && ds_stmt_track == "") ds_stmt_track = enum_val(texto, "true false nowarn")
}
function opcao_jvm(bruto,   t) {
  # So opcoes numericas/de GC conhecidas; -D... e qualquer outra sao
  # descartadas aqui (podem conter caminho, usuario ou segredo).
  if (bruto == "\002") return
  t = trim(decode_entities(bruto)); if (t == "\001") return
  if (substr(t, 1, 4) == "-Xms" && jvm_xms == "") jvm_xms = size_kib(substr(t, 5))
  else if (substr(t, 1, 4) == "-Xmx" && jvm_xmx == "") jvm_xmx = size_kib(substr(t, 5))
  else if (substr(t, 1, 4) == "-Xss" && jvm_xss == "") jvm_xss = size_kib(substr(t, 5))
  else if (substr(t, 1, 21) == "-XX:MaxMetaspaceSize=" && jvm_max_metaspace == "") jvm_max_metaspace = size_kib(substr(t, 22))
  else if (substr(t, 1, 18) == "-XX:MetaspaceSize=" && jvm_metaspace == "") jvm_metaspace = size_kib(substr(t, 19))
  else if (substr(t, 1, 24) == "-XX:MaxDirectMemorySize=" && jvm_max_direct == "") jvm_max_direct = size_kib(substr(t, 25))
  else if (substr(t, 1, 21) == "-XX:MaxGCPauseMillis=" && jvm_pausa_gc_ms == "") jvm_pausa_gc_ms = num_val(substr(t, 22), 0)
  else if (substr(t, 1, 35) == "-XX:InitiatingHeapOccupancyPercent=" && jvm_ihop == "") jvm_ihop = num_val(substr(t, 36), 0)
  else if (t == "-XX:+UseG1GC" && jvm_gc == "") jvm_gc = "G1GC"
  else if (t == "-XX:+UseZGC" && jvm_gc == "") jvm_gc = "ZGC"
  else if (t == "-XX:+UseShenandoahGC" && jvm_gc == "") jvm_gc = "Shenandoah"
  else if (t == "-XX:+UseParallelGC" && jvm_gc == "") jvm_gc = "ParallelGC"
  else if (t == "-XX:+UseConcMarkSweepGC" && jvm_gc == "") jvm_gc = "CMS"
  else if (t == "-XX:+UseSerialGC" && jvm_gc == "") jvm_gc = "SerialGC"
}
function reset_thread(origem, nome) {
  thread_total++
  thread_store = (thread_total <= 20)
  thread_depth = depth
  th_origem = origem; th_nome = nome
  th_io = ""; th_core = ""; th_max = ""; th_fila = ""
  th_keepalive_ms = ""; th_stack = ""
}
function start_element(raw,   local, parent, bruto) {
  local = local_name(raw)
  if (local == "") { fatal = "estrutura_invalida"; return }
  if (depth == 0) {
    if (root_seen) { fatal = "estrutura_invalida"; return }
    root_seen = 1
    if (local != "domain") { fatal = "raiz_inesperada"; return }
  }
  parent = (depth > 0) ? stack[depth] : ""
  depth++
  if (depth > 64) { fatal = "estrutura_invalida"; return }
  stack[depth] = local
  if (capture_target != "" && depth > capture_depth) capture_dirty = 1

  if (local == "profile" && parent == "profiles" && profile_depth == 0) {
    profile_nome = nome_generico(get_attr("name"), "perfil")
    profile_depth = depth
  } else if (local == "server-group" && parent == "server-groups" && grupo_depth == 0) {
    grupo_nome = nome_generico(get_attr("name"), "grupo")
    grupo_depth = depth
  } else if (local == "server" && parent == "subsystem" && web_server_depth == 0) {
    web_server_nome = nome_generico(get_attr("name"), "servidor")
    web_server_depth = depth
  }

  if ((local == "datasource" || local == "xa-datasource" || \
       local == "connection-definition") && ds_depth == 0 && \
      (parent == "datasources" || parent == "connection-definitions" || \
       parent == "resource-adapter" || parent == "subsystem")) {
    ds_total++
    ds_store = (ds_total <= 12)
    ds_depth = depth
    ds_tipo = local
    ds_perfil = profile_nome
    bruto = get_attr("pool-name")
    ds_nome = nome_generico(bruto, "ds")
    ds_nome_omitido = (bruto != "\002" && ds_nome == "") ? "1" : "0"
    bruto = get_attr("jndi-name")
    ds_jndi = nome_generico(bruto, "jndi")
    ds_jndi_omitido = (bruto != "\002" && ds_jndi == "") ? "1" : "0"
    ds_driver = ""
    ds_habilitado = bool_val(get_attr("enabled"))
    ds_jta = bool_val(get_attr("jta"))
    ds_pool_min = ""; ds_pool_max = ""; ds_pool_inicial = ""
    ds_prefill = ""; ds_strict_min = ""; ds_flush = ""
    ds_bloqueio_ms = ""; ds_ocioso_min = ""; ds_query_seg = ""
    ds_retry = ""; ds_retry_espera_ms = ""; ds_xa_timeout_seg = ""
    ds_validacao_bg = ""; ds_validacao_bg_ms = ""
    ds_validacao_match = ""; ds_fast_fail = ""
    ds_stmt_cache = ""; ds_stmt_share = ""; ds_stmt_track = ""
    ds_isolamento = ""
  } else if (local == "coordinator-environment" && !tx_seen) {
    tx_seen = 1
    tx_timeout = num_val(get_attr("default-timeout"), 0)
    tx_stats = bool_val(get_attr("statistics-enabled"))
    if (tx_stats == "") tx_stats = bool_val(get_attr("enable-statistics"))
  } else if ((local == "http-listener" || local == "https-listener" || \
              local == "ajp-listener") && parent == "server" && listener_depth == 0) {
    listener_total++
    listener_store = (listener_total <= 12)
    listener_depth = depth
    li_protocolo = (local == "http-listener") ? "http" : \
                   (local == "https-listener") ? "https" : "ajp"
    li_nome = nome_generico(get_attr("name"), "listener")
    li_socket = nome_generico(get_attr("socket-binding"), "socket")
    li_max_post = num_val(get_attr("max-post-size"), 1)
    li_max_header = num_val(get_attr("max-header-size"), 0)
    li_max_headers = num_val(get_attr("max-headers"), 0)
    li_max_params = num_val(get_attr("max-parameters"), 0)
    li_max_cookies = num_val(get_attr("max-cookies"), 0)
    li_max_conexoes = num_val(get_attr("max-connections"), 1)
    li_worker = nome_generico(get_attr("worker"), "generico")
    li_buffer_pool = nome_generico(get_attr("buffer-pool"), "generico")
  } else if (local == "servlet-container" && servlet_depth == 0) {
    servlet_total++
    servlet_store = (servlet_total <= 6)
    servlet_depth = depth
    sv_nome = nome_generico(get_attr("name"), "servlet")
    sv_sessao_min = num_val(get_attr("default-session-timeout"), 0)
    sv_max_sessoes = num_val(get_attr("max-sessions"), 1)
  } else if (local == "buffer-cache" && bcache_depth == 0) {
    bcache_total++
    bcache_store = (bcache_total <= 6)
    bcache_depth = depth
    bc_nome = nome_generico(get_attr("name"), "generico")
    bc_buffer_size = num_val(get_attr("buffer-size"), 0)
    bc_buffers_regiao = num_val(get_attr("buffers-per-region"), 0)
    bc_max_regioes = num_val(get_attr("max-regions"), 0)
  } else if (local == "worker" && parent == "subsystem" && thread_depth == 0) {
    reset_thread("io_worker", nome_generico(get_attr("name"), "generico"))
    th_io = num_val(get_attr("io-threads"), 0)
    th_core = num_val(get_attr("task-core-threads"), 0)
    th_max = num_val(get_attr("task-max-threads"), 0)
    th_keepalive_ms = num_val(get_attr("task-keepalive"), 0)
    th_stack = num_val(get_attr("stack-size"), 0)
  } else if (local == "buffer-pool" && parent == "subsystem" && bpool_depth == 0) {
    bpool_total++
    bpool_store = (bpool_total <= 6)
    bpool_depth = depth
    bp_nome = nome_generico(get_attr("name"), "generico")
    bp_buffer_size = num_val(get_attr("buffer-size"), 0)
    bp_buffers_slice = num_val(get_attr("buffers-per-slice"), 0)
    bp_max_memoria = num_val(get_attr("max-buffer-memory"), 0)
    bp_direto = bool_val(get_attr("direct-buffers"))
  } else if (local == "thread-pool" && parent == "thread-pools" && thread_depth == 0) {
    reset_thread("ejb", nome_generico(get_attr("name"), "generico"))
  } else if ((local == "bounded-queue-thread-pool" || \
              local == "unbounded-queue-thread-pool" || \
              local == "queueless-thread-pool") && thread_depth == 0) {
    reset_thread("threads", nome_generico(get_attr("name"), "generico"))
  } else if ((local == "short-running-threads" || \
              local == "long-running-threads") && thread_depth == 0) {
    reset_thread((local == "short-running-threads") ? "jca_curto" : "jca_longo", "")
  } else if (local == "strict-max-pool" && thread_depth == 0) {
    reset_thread("ejb_instancias", nome_generico(get_attr("name"), "generico"))
    th_max = num_val(get_attr("max-pool-size"), 0)
    th_keepalive_ms = tempo_ms(get_attr("instance-acquisition-timeout"), \
                               get_attr("instance-acquisition-timeout-unit"))
  } else if (local == "default-max-pool-size" && thread_depth == 0) {
    reset_thread("ejb_padrao", "")
    th_max = num_val(get_attr("value"), 0)
  } else if (local == "jvm" && parent == "server-group" && jvm_depth == 0) {
    jvm_total++
    jvm_store = (jvm_total <= 8)
    jvm_depth = depth
    jvm_grupo = grupo_nome
    jvm_nome = nome_generico(get_attr("name"), "generico")
    jvm_heap_ini = ""; jvm_heap_max = ""
    jvm_perm_ini = ""; jvm_perm_max = ""
    jvm_xms = ""; jvm_xmx = ""; jvm_metaspace = ""; jvm_max_metaspace = ""
    jvm_xss = ""; jvm_max_direct = ""; jvm_gc = ""
    jvm_pausa_gc_ms = ""; jvm_ihop = ""
  } else if (local == "socket-binding" && parent == "socket-binding-group") {
    bruto = nome_generico(get_attr("name"), "socket")
    if (bruto != "") {
      socket_total++
      if (socket_total <= 16) {
        add_rec("SOCKET" TAB bruto TAB traco(num_val(get_attr("port"), 0)))
      }
    }
  }

  if (jvm_depth > 0 && depth == jvm_depth + 1) {
    if (local == "heap") {
      if (jvm_heap_ini == "") jvm_heap_ini = size_kib(get_attr("size"))
      if (jvm_heap_max == "") jvm_heap_max = size_kib(get_attr("max-size"))
    } else if (local == "permgen") {
      if (jvm_perm_ini == "") jvm_perm_ini = size_kib(get_attr("size"))
      if (jvm_perm_max == "") jvm_perm_max = size_kib(get_attr("max-size"))
    }
  }
  if (jvm_depth > 0 && local == "option" && parent == "jvm-options" && \
      depth == jvm_depth + 2) {
    opcao_jvm(get_attr("value"))
  }
  if (thread_depth > 0 && depth == thread_depth + 1) {
    if (local == "max-threads" && th_max == "") th_max = num_val(get_attr("count"), 0)
    else if (local == "core-threads" && th_core == "") th_core = num_val(get_attr("count"), 0)
    else if (local == "queue-length" && th_fila == "") th_fila = num_val(get_attr("count"), 0)
    else if (local == "keepalive-time" && th_keepalive_ms == "") {
      th_keepalive_ms = tempo_ms(get_attr("time"), get_attr("unit"))
    }
  }

  # Captura de texto: somente elementos da lista branca dentro do datasource.
  if (ds_depth > 0 && ds_store && capture_target == "") {
    if (depth == ds_depth + 1 && local == "driver") {
      capture_target = "ds_driver"
    } else if (depth == ds_depth + 1 && local == "transaction-isolation") {
      capture_target = "ds_isolamento"
    } else if (depth == ds_depth + 2 && (parent == "pool" || parent == "xa-pool")) {
      if (local == "min-pool-size") capture_target = "pool_min"
      else if (local == "max-pool-size") capture_target = "pool_max"
      else if (local == "initial-pool-size") capture_target = "pool_inicial"
      else if (local == "prefill") capture_target = "prefill"
      else if (local == "use-strict-min") capture_target = "strict_min"
      else if (local == "flush-strategy") capture_target = "flush"
    } else if (depth == ds_depth + 2 && parent == "timeout") {
      if (local == "blocking-timeout-millis") capture_target = "bloqueio_ms"
      else if (local == "idle-timeout-minutes") capture_target = "ocioso_min"
      else if (local == "query-timeout") capture_target = "query_seg"
      else if (local == "allocation-retry") capture_target = "retry"
      else if (local == "allocation-retry-wait-millis") capture_target = "retry_espera_ms"
      else if (local == "xa-resource-timeout") capture_target = "xa_timeout_seg"
    } else if (depth == ds_depth + 2 && parent == "validation") {
      if (local == "background-validation") capture_target = "validacao_bg"
      else if (local == "background-validation-millis") capture_target = "validacao_bg_ms"
      else if (local == "validate-on-match") capture_target = "validacao_match"
      else if (local == "use-fast-fail") capture_target = "fast_fail"
    } else if (depth == ds_depth + 2 && parent == "statement") {
      if (local == "prepared-statement-cache-size") capture_target = "stmt_cache"
      else if (local == "share-prepared-statements") capture_target = "stmt_share"
      else if (local == "track-statements") capture_target = "stmt_track"
    }
    if (capture_target != "") {
      capture_depth = depth; capture_text = ""; capture_dirty = 0
    }
  }
}
function end_element(raw,   local) {
  local = local_name(raw)
  if (local == "" || depth == 0 || stack[depth] != local) {
    fatal = "estrutura_invalida"; return
  }
  if (capture_target != "" && depth == capture_depth) {
    if (!capture_dirty) assign_capture(capture_target, capture_text)
    capture_target = ""; capture_text = ""
  }
  if (ds_depth > 0 && depth == ds_depth) {
    if (ds_store) {
      add_rec("DS" TAB ds_tipo TAB traco(ds_perfil) TAB traco(ds_nome) TAB \
        ds_nome_omitido TAB traco(ds_jndi) TAB ds_jndi_omitido TAB \
        traco(ds_driver) TAB traco(ds_habilitado) TAB traco(ds_jta) TAB \
        traco(ds_pool_min) TAB traco(ds_pool_max) TAB traco(ds_pool_inicial) TAB \
        traco(ds_prefill) TAB traco(ds_strict_min) TAB traco(ds_flush) TAB \
        traco(ds_bloqueio_ms) TAB traco(ds_ocioso_min) TAB traco(ds_query_seg) TAB \
        traco(ds_retry) TAB traco(ds_retry_espera_ms) TAB traco(ds_xa_timeout_seg) TAB \
        traco(ds_validacao_bg) TAB traco(ds_validacao_bg_ms) TAB \
        traco(ds_validacao_match) TAB traco(ds_fast_fail) TAB \
        traco(ds_stmt_cache) TAB traco(ds_stmt_share) TAB traco(ds_stmt_track) TAB \
        traco(ds_isolamento))
    }
    ds_depth = 0
  }
  if (listener_depth > 0 && depth == listener_depth) {
    if (listener_store) {
      add_rec("LISTENER" TAB li_protocolo TAB traco(li_nome) TAB traco(li_socket) TAB \
        traco(li_max_post) TAB traco(li_max_header) TAB traco(li_max_headers) TAB \
        traco(li_max_params) TAB traco(li_max_cookies) TAB traco(li_max_conexoes) TAB \
        traco(li_worker) TAB traco(li_buffer_pool))
    }
    listener_depth = 0
  }
  if (servlet_depth > 0 && depth == servlet_depth) {
    if (servlet_store) {
      add_rec("SERVLET" TAB traco(sv_nome) TAB traco(sv_sessao_min) TAB traco(sv_max_sessoes))
    }
    servlet_depth = 0
  }
  if (bcache_depth > 0 && depth == bcache_depth) {
    if (bcache_store) {
      add_rec("BCACHE" TAB traco(bc_nome) TAB traco(bc_buffer_size) TAB \
        traco(bc_buffers_regiao) TAB traco(bc_max_regioes))
    }
    bcache_depth = 0
  }
  if (thread_depth > 0 && depth == thread_depth) {
    if (thread_store) {
      add_rec("THREAD" TAB th_origem TAB traco(th_nome) TAB traco(th_io) TAB \
        traco(th_core) TAB traco(th_max) TAB traco(th_fila) TAB \
        traco(th_keepalive_ms) TAB traco(th_stack))
    }
    thread_depth = 0
  }
  if (bpool_depth > 0 && depth == bpool_depth) {
    if (bpool_store) {
      add_rec("BPOOL" TAB traco(bp_nome) TAB traco(bp_buffer_size) TAB \
        traco(bp_buffers_slice) TAB traco(bp_max_memoria) TAB traco(bp_direto))
    }
    bpool_depth = 0
  }
  if (jvm_depth > 0 && depth == jvm_depth) {
    if (jvm_store) {
      add_rec("JVM" TAB traco(jvm_grupo) TAB traco(jvm_nome) TAB \
        traco(jvm_heap_ini) TAB traco(jvm_heap_max) TAB \
        traco(jvm_perm_ini) TAB traco(jvm_perm_max) TAB \
        traco(jvm_xms) TAB traco(jvm_xmx) TAB \
        traco(jvm_metaspace) TAB traco(jvm_max_metaspace) TAB \
        traco(jvm_xss) TAB traco(jvm_max_direct) TAB traco(jvm_gc) TAB \
        traco(jvm_pausa_gc_ms) TAB traco(jvm_ihop))
    }
    jvm_depth = 0
  }
  if (profile_depth > 0 && depth == profile_depth) {
    profile_depth = 0; profile_nome = ""
  }
  if (grupo_depth > 0 && depth == grupo_depth) {
    grupo_depth = 0; grupo_nome = ""
  }
  if (web_server_depth > 0 && depth == web_server_depth) {
    web_server_depth = 0; web_server_nome = ""
  }
  depth--
}
function process_tag(content,   t, i, c, nome, resto, selfclosing, anome, aval, quote, j, k) {
  t = trim(content)
  if (substr(t, 1, 1) == "/") {
    nome = trim(substr(t, 2))
    if (nome == "" || index(nome, " ") > 0 || index(nome, TAB) > 0) {
      fatal = "estrutura_invalida"; return
    }
    end_element(nome); return
  }
  selfclosing = 0
  if (substr(t, length(t), 1) == "/") {
    selfclosing = 1
    t = trim(substr(t, 1, length(t) - 1))
  }
  i = 1
  while (i <= length(t)) {
    c = substr(t, i, 1)
    if (is_ws(c)) break
    i++
  }
  nome = substr(t, 1, i - 1)
  resto = substr(t, i)
  attr_n = 0
  while (1) {
    resto = ltrim(resto)
    if (resto == "") break
    i = 1
    while (i <= length(resto)) {
      c = substr(resto, i, 1)
      if (c == "=" || is_ws(c)) break
      i++
    }
    anome = substr(resto, 1, i - 1)
    resto = ltrim(substr(resto, i))
    if (anome == "" || substr(resto, 1, 1) != "=") {
      fatal = "estrutura_invalida"; return
    }
    resto = ltrim(substr(resto, 2))
    quote = substr(resto, 1, 1)
    if (quote != "\"" && quote != "\047") {
      fatal = "estrutura_invalida"; return
    }
    j = index(substr(resto, 2), quote)
    if (j == 0) { fatal = "estrutura_invalida"; return }
    aval = substr(resto, 2, j - 1)
    resto = substr(resto, j + 2)
    for (k = 1; k <= attr_n; k++) {
      if (attr_nomes[k] == anome) { fatal = "estrutura_invalida"; return }
    }
    attr_n++
    if (attr_n > 64) { fatal = "estrutura_invalida"; return }
    attr_nomes[attr_n] = anome
    attr_vals[attr_n] = aval
  }
  start_element(nome)
  if (!fatal && selfclosing) end_element(nome)
}
function text_char(c) {
  if (capture_target != "") {
    if (length(capture_text) < 512) capture_text = capture_text c
    else capture_dirty = 1
  } else if (depth == 0 && !is_ws(c)) {
    fatal = "estrutura_invalida"
  }
}
function emit_texto(s,   i) {
  for (i = 1; i <= length(s); i++) text_char(substr(s, i, 1))
}
function cdata_char(c,   p) {
  cdata_pending = cdata_pending c
  if (cdata_pending == "]]>") { mode = "text"; cdata_pending = ""; return }
  if (cdata_pending == "]" || cdata_pending == "]]") return
  p = cdata_pending
  if (length(p) > 2 && substr(p, length(p) - 1) == "]]") {
    emit_texto(substr(p, 1, length(p) - 2)); cdata_pending = "]]"
  } else if (substr(p, length(p), 1) == "]") {
    emit_texto(substr(p, 1, length(p) - 1)); cdata_pending = "]"
  } else {
    emit_texto(p); cdata_pending = ""
  }
}
function decl_char(c) {
  if (decl_quote != "") {
    if (c == decl_quote) decl_quote = ""
  } else if (c == "\"" || c == "\047") decl_quote = c
  else if (c == "[") decl_brackets++
  else if (c == "]") { if (decl_brackets > 0) decl_brackets-- }
  else if (c == ">" && decl_brackets == 0) mode = "text"
}
function process_char(c) {
  if (mode == "text") {
    if (c == "<") { mode = "lt"; text_tail = "" }
    else {
      if (c == ">" && text_tail == "]]") { fatal = "estrutura_invalida"; return }
      text_tail = text_tail c
      if (length(text_tail) > 2) text_tail = substr(text_tail, length(text_tail) - 1)
      text_char(c)
    }
  } else if (mode == "lt") {
    if (c == "!") mode = "lt_bang"
    else if (c == "?") { mode = "pi"; pi_prev = "" }
    else if (c == "/") { mode = "tag"; tag_buf = "/"; tag_quote = "" }
    else if ((c >= "a" && c <= "z") || (c >= "A" && c <= "Z") || c == "_") {
      mode = "tag"; tag_buf = c; tag_quote = ""
    } else fatal = "estrutura_invalida"
  } else if (mode == "lt_bang") {
    if (c == "-") mode = "lt_bang_dash"
    else if (c == "[") { mode = "lt_bang_bracket"; bracket_buf = "[" }
    else {
      if (root_seen) { fatal = "estrutura_invalida"; return }
      mode = "decl"; decl_brackets = 0; decl_quote = ""
      decl_char(c)
    }
  } else if (mode == "lt_bang_dash") {
    if (c == "-") { mode = "comment"; comment_tail = "" }
    else fatal = "estrutura_invalida"
  } else if (mode == "lt_bang_bracket") {
    bracket_buf = bracket_buf c
    if (substr("[CDATA[", 1, length(bracket_buf)) != bracket_buf) {
      fatal = "estrutura_invalida"
    } else if (bracket_buf == "[CDATA[") {
      if (depth == 0) { fatal = "estrutura_invalida"; return }
      mode = "cdata"; cdata_pending = ""
    }
  } else if (mode == "comment") {
    comment_tail = comment_tail c
    if (length(comment_tail) > 3) comment_tail = substr(comment_tail, length(comment_tail) - 2)
    if (comment_tail == "-->") mode = "text"
  } else if (mode == "cdata") {
    cdata_char(c)
  } else if (mode == "pi") {
    if (c == ">" && pi_prev == "?") mode = "text"
    else pi_prev = c
  } else if (mode == "decl") {
    decl_char(c)
  } else if (mode == "tag") {
    if (tag_quote != "") {
      if (c == "<") { fatal = "estrutura_invalida"; return }
      tag_buf = tag_buf c
      if (c == tag_quote) tag_quote = ""
    } else if (c == "\"" || c == "\047") {
      tag_quote = c; tag_buf = tag_buf c
    } else if (c == ">") {
      mode = "text"; text_tail = ""
      process_tag(tag_buf)
      tag_buf = ""
    } else if (c == "<") {
      fatal = "estrutura_invalida"
    } else tag_buf = tag_buf c
    if (length(tag_buf) > 65536) fatal = "estrutura_invalida"
  }
}
BEGIN {
  TAB = sprintf("%c", 9); CR = sprintf("%c", 13); LF = sprintf("%c", 10)
  mode = "text"; depth = 0; root_seen = 0; fatal = ""
  rec_n = 0; attr_n = 0; primeira_linha = 0
  profile_depth = 0; profile_nome = ""
  grupo_depth = 0; grupo_nome = ""
  web_server_depth = 0; web_server_nome = ""
  ds_depth = 0; ds_total = 0; ds_store = 0
  listener_depth = 0; listener_total = 0; listener_store = 0
  servlet_depth = 0; servlet_total = 0; servlet_store = 0
  bcache_depth = 0; bcache_total = 0; bcache_store = 0
  thread_depth = 0; thread_total = 0; thread_store = 0
  bpool_depth = 0; bpool_total = 0; bpool_store = 0
  jvm_depth = 0; jvm_total = 0; jvm_store = 0
  socket_total = 0
  tx_seen = 0; tx_timeout = ""; tx_stats = ""
  capture_target = ""; capture_depth = 0; capture_text = ""; capture_dirty = 0
  text_tail = ""; tag_buf = ""; tag_quote = ""
  comment_tail = ""; cdata_pending = ""; pi_prev = ""
  bracket_buf = ""; decl_brackets = 0; decl_quote = ""
}
{
  if (fatal) next
  linha = $0
  if (!primeira_linha) {
    primeira_linha = 1
    if (substr(linha, 1, 3) == "\357\273\277") linha = substr(linha, 4)
  }
  s = linha LF
  for (i = 1; i <= length(s); i++) {
    process_char(substr(s, i, 1))
    if (fatal) break
  }
}
END {
  if (fatal) {
    print "STATUS" TAB "invalido" TAB fatal
    exit
  }
  if (mode != "text" || depth != 0 || !root_seen) {
    print "STATUS" TAB "invalido" TAB "estrutura_invalida"
    exit
  }
  print "STATUS" TAB "ok" TAB "-"
  print "TOTAIS" TAB ds_total TAB listener_total TAB thread_total TAB jvm_total
  print "TX" TAB traco(tx_timeout) TAB traco(tx_stats)
  for (i = 1; i <= rec_n; i++) print rec[i]
}
AWK
)
  local timeout_seg=5 saida="" rc=0 status_lida="" motivo_lido=""
  [ "$MODO" = "completo" ] && timeout_seg=10
  # LC_ALL=C: parser orientado a bytes — BOM, CRLF e bytes não-UTF-8 em
  # campos descartados não mudam o resultado conforme o locale da VM.
  saida=$(rodar_timeout "$timeout_seg" env LC_ALL=C awk "$programa" "$candidato"); rc=$?
  if [ "$rc" -eq 124 ] || [ "$rc" -eq 137 ]; then
    DIAG_FLUIG_STATUS="invalido"; DIAG_FLUIG_MOTIVO="tempo_limite"
    DIAG_FLUIG_RESSALVA="Leitura do arquivo estourou o tempo limite; nenhum valor foi aproveitado."
    return 0
  fi
  if [ -z "$saida" ]; then
    DIAG_FLUIG_STATUS="invalido"; DIAG_FLUIG_MOTIVO="estrutura_invalida"
    DIAG_FLUIG_RESSALVA="Não foi possível interpretar o arquivo com segurança; nenhum valor foi aproveitado."
    return 0
  fi
  local campo_ok
  while IFS= read -r linha; do
    [ -n "$linha" ] || continue
    IFS="$(printf '\t')" read -r -a c <<< "$linha"
    # Defesa em profundidade: nenhum campo fora do alfabeto seguro entra.
    campo_ok=1
    for i in "${!c[@]}"; do
      fluig_campo_seguro "${c[$i]}" || campo_ok=0
    done
    [ "$campo_ok" -eq 1 ] || continue
    case "${c[0]}" in
      STATUS) status_lida="${c[1]:-}"; motivo_lido="${c[2]:-}" ;;
      TOTAIS)
        if [ "${#c[@]}" -eq 5 ]; then
          fluig_numero_seguro "${c[1]}" && [ "${c[1]}" != "-" ] && DIAG_FLUIG_DS_TOTAL="${c[1]}"
          fluig_numero_seguro "${c[2]}" && [ "${c[2]}" != "-" ] && DIAG_FLUIG_LISTENER_TOTAL="${c[2]}"
          fluig_numero_seguro "${c[3]}" && [ "${c[3]}" != "-" ] && DIAG_FLUIG_THREADS_TOTAL="${c[3]}"
          fluig_numero_seguro "${c[4]}" && [ "${c[4]}" != "-" ] && DIAG_FLUIG_JVM_TOTAL="${c[4]}"
        fi ;;
      TX)
        if [ "${#c[@]}" -eq 3 ]; then
          fluig_numero_seguro "${c[1]}" && [ "${c[1]}" != "-" ] && DIAG_FLUIG_TX_TIMEOUT_SEG="${c[1]}"
          case "${c[2]}" in 0|1) DIAG_FLUIG_TX_ESTATISTICAS="${c[2]}" ;; esac
        fi ;;
      DS)       [ "${#c[@]}" -eq 30 ] && FLUIG_DS_LINHAS+=("$linha") ;;
      LISTENER) [ "${#c[@]}" -eq 12 ] && FLUIG_LISTENER_LINHAS+=("$linha") ;;
      SERVLET)  [ "${#c[@]}" -eq 4 ]  && FLUIG_SERVLET_LINHAS+=("$linha") ;;
      BCACHE)   [ "${#c[@]}" -eq 5 ]  && FLUIG_BCACHE_LINHAS+=("$linha") ;;
      THREAD)   [ "${#c[@]}" -eq 9 ]  && FLUIG_THREAD_LINHAS+=("$linha") ;;
      BPOOL)    [ "${#c[@]}" -eq 6 ]  && FLUIG_BPOOL_LINHAS+=("$linha") ;;
      JVM)      [ "${#c[@]}" -eq 16 ] && FLUIG_JVM_LINHAS+=("$linha") ;;
      SOCKET)   [ "${#c[@]}" -eq 3 ]  && FLUIG_SOCKET_LINHAS+=("$linha") ;;
    esac
  done <<EOF
$saida
EOF
  if [ "$status_lida" != "ok" ]; then
    FLUIG_DS_LINHAS=(); FLUIG_LISTENER_LINHAS=(); FLUIG_SERVLET_LINHAS=()
    FLUIG_BCACHE_LINHAS=(); FLUIG_THREAD_LINHAS=(); FLUIG_BPOOL_LINHAS=()
    FLUIG_JVM_LINHAS=(); FLUIG_SOCKET_LINHAS=()
    DIAG_FLUIG_DS_TOTAL=0; DIAG_FLUIG_LISTENER_TOTAL=0
    DIAG_FLUIG_THREADS_TOTAL=0; DIAG_FLUIG_JVM_TOTAL=0
    DIAG_FLUIG_TX_TIMEOUT_SEG=-1; DIAG_FLUIG_TX_ESTATISTICAS=-1
    DIAG_FLUIG_STATUS="invalido"
    case "$motivo_lido" in
      raiz_inesperada)
        DIAG_FLUIG_MOTIVO="raiz_inesperada"
        DIAG_FLUIG_RESSALVA="O arquivo localizado não parece um domain.xml do Fluig/WildFly; nenhum valor foi aproveitado." ;;
      *)
        DIAG_FLUIG_MOTIVO="estrutura_invalida"
        DIAG_FLUIG_RESSALVA="Não foi possível interpretar o arquivo com segurança; nenhum valor foi aproveitado." ;;
    esac
    return 0
  fi
  DIAG_FLUIG_STATUS="ok"; DIAG_FLUIG_MOTIVO=""
  if [ "${#FLUIG_DS_LINHAS[@]}" -eq 0 ] && [ "${#FLUIG_LISTENER_LINHAS[@]}" -eq 0 ] \
     && [ "${#FLUIG_THREAD_LINHAS[@]}" -eq 0 ] && [ "${#FLUIG_JVM_LINHAS[@]}" -eq 0 ] \
     && [ "$DIAG_FLUIG_TX_TIMEOUT_SEG" -lt 0 ]; then
    DIAG_FLUIG_RESSALVA="Arquivo lido, mas nenhum campo conhecido foi encontrado; pode ser outro perfil ou versão."
  fi
  return 0
}

# --- Avaliação: limiares e alertas ----------------------------------------------
avaliar_tudo() {
  local linha
  local -a c=()

  # Disco e inode (impacto alto: vai primeiro no resumo)
  declare -A disco_alerta_visto=()
  for linha in "${DISCOS_LINHAS[@]}"; do
    IFS="$(printf '\t')" read -r -a c <<< "$linha"
    local montagem="${c[0]}" disp="${c[4]}" uso="${c[5]}" inode="${c[6]}"
    # Bind mounts do mesmo filesystem não geram alerta duplicado
    local chave_disco="${c[8]}|$uso|$inode"
    [ -n "${disco_alerta_visto[$chave_disco]:-}" ] && continue
    disco_alerta_visto[$chave_disco]=1
    montagem=$(sanitizar_caminho_exibicao "$montagem")
    if eh_inteiro "$uso" && [ "$uso" -ge 0 ]; then
      if [ "$uso" -ge "$LIM_DISCO_CRITICO" ] || { eh_inteiro "$disp" && [ "$disp" -ge 0 ] && [ "$disp" -lt 1048576 ]; }; then
        registrar_alerta 2 "disco_uso_pct" "$uso" "$LIM_DISCO_CRITICO" \
          "Disco $montagem em ${uso}% ($(fmt_kib "$disp") livres)"
      elif [ "$uso" -ge "$LIM_DISCO_ATENCAO" ]; then
        registrar_alerta 1 "disco_uso_pct" "$uso" "$LIM_DISCO_ATENCAO" \
          "Disco $montagem em ${uso}% ($(fmt_kib "$disp") livres)"
      fi
    fi
    if eh_inteiro "$inode" && [ "$inode" -ge 0 ]; then
      if [ "$inode" -ge "$LIM_INODE_CRITICO" ]; then
        registrar_alerta 2 "inode_uso_pct" "$inode" "$LIM_INODE_CRITICO" \
          "Inodes de $montagem em ${inode}% (muitos arquivos pequenos)"
      elif [ "$inode" -ge "$LIM_INODE_ATENCAO" ]; then
        registrar_alerta 1 "inode_uso_pct" "$inode" "$LIM_INODE_ATENCAO" \
          "Inodes de $montagem em ${inode}% (muitos arquivos pequenos)"
      fi
    fi
  done
  if [ "$APAGADOS_KIB" -ge 5242880 ]; then
    registrar_alerta 2 "apagados_abertos_kib" "$APAGADOS_KIB" "5242880" \
      "Arquivos apagados mas ainda abertos retêm $(fmt_kib "$APAGADOS_KIB") (df não fecha com du)"
  elif [ "$APAGADOS_KIB" -ge 1048576 ]; then
    registrar_alerta 1 "apagados_abertos_kib" "$APAGADOS_KIB" "1048576" \
      "Arquivos apagados mas ainda abertos retêm $(fmt_kib "$APAGADOS_KIB") (df não fecha com du)"
  fi

  # OOM
  if [ "$DIAG_OOM_24H" -gt 0 ]; then
    registrar_alerta 2 "oom_24h" "$DIAG_OOM_24H" "0" \
      "OOM killer agiu ${DIAG_OOM_24H}x nas últimas 24h (processo morto por falta de memória)"
  elif [ "$DIAG_OOM_7D" -gt 0 ]; then
    registrar_alerta 1 "oom_7d" "$DIAG_OOM_7D" "0" \
      "OOM killer agiu ${DIAG_OOM_7D}x no período consultado (até 7 dias)"
  fi

  # Serviços falhos
  if [ "${#SERVICOS_FALHOS_LINHAS[@]}" -gt 0 ]; then
    local app_falhou=0 nomes=""
    for linha in "${SERVICOS_FALHOS_LINHAS[@]}"; do
      IFS="$(printf '\t')" read -r -a c <<< "$linha"
      nomes="${nomes:+$nomes, }${c[0]}"
      case "$(minusculas "${c[0]}")" in
        *fluig*|*wildfly*|*jboss*|*protheus*|*appserver*|*java*) app_falhou=1 ;;
      esac
    done
    if [ "$app_falhou" -eq 1 ]; then
      registrar_alerta 2 "servicos_falhos" "${#SERVICOS_FALHOS_LINHAS[@]}" "0" \
        "Serviço da aplicação falho: $(truncar "$nomes" 80)"
    else
      registrar_alerta 1 "servicos_falhos" "${#SERVICOS_FALHOS_LINHAS[@]}" "0" \
        "Serviços systemd falhos: $(truncar "$nomes" 80)"
    fi
  fi

  # Memória disponível (MemAvailable, nunca MemFree sozinho)
  if [ "$DIAG_MEM_DISP_D" -ge 0 ]; then
    if [ "$DIAG_MEM_DISP_D" -lt "$LIM_MEM_DISP_CRITICO" ] || \
       { [ "$DIAG_MEM_DISP_KIB" -lt 262144 ] && [ "$DIAG_MEM_DISP_D" -lt 200 ]; }; then
      registrar_alerta 2 "memoria_disponivel_pct" "$(json_decimos "$DIAG_MEM_DISP_D")" "10" \
        "Memória disponível baixa: $(fmt_kib "$DIAG_MEM_DISP_KIB") de $(fmt_kib "$DIAG_MEM_TOTAL_KIB") ($(fmt_decimos "$DIAG_MEM_DISP_D")%)"
    elif [ "$DIAG_MEM_DISP_D" -lt "$LIM_MEM_DISP_ATENCAO" ]; then
      registrar_alerta 1 "memoria_disponivel_pct" "$(json_decimos "$DIAG_MEM_DISP_D")" "20" \
        "Memória disponível em $(fmt_decimos "$DIAG_MEM_DISP_D")% ($(fmt_kib "$DIAG_MEM_DISP_KIB") de $(fmt_kib "$DIAG_MEM_TOTAL_KIB"))"
    fi
  fi
  # Swap: usada parada é resíduo; swapando agora é pressão real
  local swap_atividade=0
  if [ "$DIAG_SWAP_IN_DELTA" -gt 0 ] || [ "$DIAG_SWAP_OUT_DELTA" -gt 0 ]; then swap_atividade=1; fi
  if [ "$DIAG_SWAP_TOTAL_KIB" -gt 0 ] && [ "$DIAG_SWAP_USADA_D" -ge 600 ] && [ "$swap_atividade" -eq 1 ]; then
    registrar_alerta 2 "swap_uso_pct" "$(json_decimos "$DIAG_SWAP_USADA_D")" "60" \
      "Swap em $(fmt_decimos "$DIAG_SWAP_USADA_D")% e com atividade agora (pressão de memória atual)"
  elif [ "$DIAG_SWAP_TOTAL_KIB" -gt 0 ] && { [ "$DIAG_SWAP_USADA_D" -ge 250 ] || [ "$swap_atividade" -eq 1 ]; }; then
    registrar_alerta 1 "swap_uso_pct" "$(json_decimos "$DIAG_SWAP_USADA_D")" "25" \
      "Swap em uso: $(fmt_kib "$DIAG_SWAP_USADA_KIB") de $(fmt_kib "$DIAG_SWAP_TOTAL_KIB") ($(fmt_decimos "$DIAG_SWAP_USADA_D")%)$([ "$swap_atividade" -eq 1 ] && printf ', com atividade na janela')"
  fi
  if [ "$DIAG_SWAP_TOTAL_KIB" -eq 0 ] && [ "$DIAG_MEM_DISP_D" -ge 0 ] && [ "$DIAG_MEM_DISP_D" -lt 200 ]; then
    registrar_nota "Sem swap e memória pressionada: sem margem, o kernel mata processo (OOM) direto."
  fi
  # PSI memória/IO
  if [ "$DIAG_PSI_MEM_FULL60_C" -gt 500 ]; then
    registrar_alerta 2 "psi_memoria_full_avg60" "$(json_centesimos "$DIAG_PSI_MEM_FULL60_C")" "5" \
      "Pressão de memória (PSI full 60s) em $(fmt_centesimos "$DIAG_PSI_MEM_FULL60_C")%: tarefas paradas esperando memória"
  elif [ "$DIAG_PSI_MEM_SOME60_C" -gt 1000 ]; then
    registrar_alerta 1 "psi_memoria_some_avg60" "$(json_centesimos "$DIAG_PSI_MEM_SOME60_C")" "10" \
      "Pressão de memória (PSI some 60s) em $(fmt_centesimos "$DIAG_PSI_MEM_SOME60_C")%"
  fi
  if [ "$DIAG_PSI_IO_FULL60_C" -gt 500 ]; then
    registrar_alerta 2 "psi_io_full_avg60" "$(json_centesimos "$DIAG_PSI_IO_FULL60_C")" "5" \
      "Pressão de IO (PSI full 60s) em $(fmt_centesimos "$DIAG_PSI_IO_FULL60_C")%: tarefas paradas esperando disco/rede"
  elif [ "$DIAG_PSI_IO_SOME60_C" -gt 1000 ]; then
    registrar_alerta 1 "psi_io_some_avg60" "$(json_centesimos "$DIAG_PSI_IO_SOME60_C")" "10" \
      "Pressão de IO (PSI some 60s) em $(fmt_centesimos "$DIAG_PSI_IO_SOME60_C")%"
  fi

  # CPU: load por núcleo, uso, steal, iowait
  local load1_pn load5_pn
  load1_pn=$(load_por_nucleo_c "$DIAG_LOAD1_C")
  load5_pn=$(load_por_nucleo_c "$DIAG_LOAD5_C")
  if [ "$load1_pn" -gt "$LIM_LOAD_POR_NUCLEO_CRITICO" ] && [ "$load5_pn" -gt "$LIM_LOAD_POR_NUCLEO_CRITICO" ]; then
    registrar_alerta 2 "load1_por_nucleo" "$(json_centesimos "$load1_pn")" "1" \
      "Load alto sustentado: $(fmt_centesimos "$load1_pn") por núcleo (${DIAG_NUCLEOS} núcleos)"
  elif [ "$load1_pn" -ge "$LIM_LOAD_POR_NUCLEO_ATENCAO" ]; then
    registrar_alerta 1 "load1_por_nucleo" "$(json_centesimos "$load1_pn")" "0.7" \
      "Load em $(fmt_centesimos "$load1_pn") por núcleo (${DIAG_NUCLEOS} núcleos)"
  fi
  if [ "$DIAG_CPU_USO_D" -ge "$LIM_CPU_USO_CRITICO" ]; then
    registrar_alerta 2 "cpu_uso_pct" "$(json_decimos "$DIAG_CPU_USO_D")" "90" \
      "CPU ocupada em $(fmt_decimos "$DIAG_CPU_USO_D")% na janela de amostragem"
  elif [ "$DIAG_CPU_USO_D" -ge "$LIM_CPU_USO_ATENCAO" ]; then
    registrar_alerta 1 "cpu_uso_pct" "$(json_decimos "$DIAG_CPU_USO_D")" "75" \
      "CPU ocupada em $(fmt_decimos "$DIAG_CPU_USO_D")% na janela de amostragem"
  fi
  if [ "$DIAG_CPU_STEAL_D" -ge "$LIM_STEAL_CRITICO" ]; then
    registrar_alerta 2 "cpu_steal_pct" "$(json_decimos "$DIAG_CPU_STEAL_D")" "15" \
      "Steal em $(fmt_decimos "$DIAG_CPU_STEAL_D")%: hipervisor roubando CPU da VM (host saturado/vizinho barulhento)"
  elif [ "$DIAG_CPU_STEAL_D" -ge "$LIM_STEAL_ATENCAO" ]; then
    registrar_alerta 1 "cpu_steal_pct" "$(json_decimos "$DIAG_CPU_STEAL_D")" "5" \
      "Steal em $(fmt_decimos "$DIAG_CPU_STEAL_D")%: hipervisor segurando CPU da VM"
  fi
  if [ "$DIAG_CPU_IOWAIT_D" -ge "$LIM_IOWAIT_CRITICO" ]; then
    registrar_alerta 2 "cpu_iowait_pct" "$(json_decimos "$DIAG_CPU_IOWAIT_D")" "25" \
      "Iowait em $(fmt_decimos "$DIAG_CPU_IOWAIT_D")%: CPU esperando disco/rede"
  elif [ "$DIAG_CPU_IOWAIT_D" -ge "$LIM_IOWAIT_ATENCAO" ]; then
    registrar_alerta 1 "cpu_iowait_pct" "$(json_decimos "$DIAG_CPU_IOWAIT_D")" "10" \
      "Iowait em $(fmt_decimos "$DIAG_CPU_IOWAIT_D")%: CPU esperando disco/rede"
  fi
  if [ "$DIAG_PSI_CPU_SOME60_C" -gt 1000 ] && [ "$DIAG_CPU_USO_D" -lt "$LIM_CPU_USO_ATENCAO" ]; then
    registrar_alerta 1 "psi_cpu_some_avg60" "$(json_centesimos "$DIAG_PSI_CPU_SOME60_C")" "10" \
      "Pressão de CPU (PSI some 60s) em $(fmt_centesimos "$DIAG_PSI_CPU_SOME60_C")% apesar do uso instantâneo menor"
  fi

  # Aplicações: heap x RAM, Xmx ausente, limite de FDs
  local soma_xmx=0 qtd_jvm=0 qtd_sem_xmx=0
  for linha in "${APPS_LINHAS[@]}"; do
    IFS="$(printf '\t')" read -r -a c <<< "$linha"
    local tipo="${c[0]}" rotulo="${c[1]}" pid="${c[2]}" xmx="${c[10]}" fd_limite="${c[14]}"
    local portas_txt=""
    [ "${c[15]}" != "-" ] && portas_txt=", porta(s) ${c[15]}"
    case "$tipo" in
      fluig|wildfly|jvm)
        qtd_jvm=$(( qtd_jvm + 1 ))
        if eh_inteiro "$xmx" && [ "$xmx" -gt 0 ]; then
          soma_xmx=$(( soma_xmx + xmx ))
          if [ "$DIAG_MEM_TOTAL_KIB" -gt 0 ]; then
            local xmx_pct_d
            xmx_pct_d=$(pct_decimos "$xmx" "$DIAG_MEM_TOTAL_KIB")
            if [ "$xmx_pct_d" -gt 900 ]; then
              registrar_alerta 2 "xmx_ram_pct" "$(json_decimos "$xmx_pct_d")" "90" \
                "$rotulo (PID $pid$portas_txt): Xmx de $(fmt_kib "$xmx") é $(fmt_decimos "$xmx_pct_d")% da RAM, sem margem para o SO"
            elif [ "$xmx_pct_d" -gt 750 ]; then
              registrar_alerta 1 "xmx_ram_pct" "$(json_decimos "$xmx_pct_d")" "75" \
                "$rotulo (PID $pid$portas_txt): Xmx de $(fmt_kib "$xmx") é $(fmt_decimos "$xmx_pct_d")% da RAM"
            fi
          fi
        else
          qtd_sem_xmx=$(( qtd_sem_xmx + 1 ))
          registrar_alerta 1 "xmx_ausente" "null" "null" \
            "$rotulo (PID $pid$portas_txt) sem -Xmx definido: heap implícito da JVM em servidor de aplicação"
        fi
        if eh_inteiro "$fd_limite" && [ "$fd_limite" -ge 0 ]; then
          if [ "$fd_limite" -lt "$LIM_FD_JVM_CRITICO" ]; then
            registrar_alerta 2 "jvm_max_open_files" "$fd_limite" "$LIM_FD_JVM_CRITICO" \
              "$rotulo (PID $pid$portas_txt): limite de arquivos abertos baixo ($fd_limite); risco de 'Too many open files'"
          elif [ "$fd_limite" -lt "$LIM_FD_JVM_ATENCAO" ]; then
            registrar_alerta 1 "jvm_max_open_files" "$fd_limite" "$LIM_FD_JVM_ATENCAO" \
              "$rotulo (PID $pid$portas_txt): limite de arquivos abertos em $fd_limite"
          fi
        fi
        ;;
    esac
  done
  if [ "$qtd_jvm" -gt 1 ] && [ "$soma_xmx" -gt 0 ] && [ "$DIAG_MEM_TOTAL_KIB" -gt 0 ]; then
    local soma_pct_d
    soma_pct_d=$(pct_decimos "$soma_xmx" "$DIAG_MEM_TOTAL_KIB")
    if [ "$soma_pct_d" -gt "$LIM_XMX_RAM_CRITICO" ]; then
      registrar_alerta 2 "soma_xmx_ram_pct" "$(json_decimos "$soma_pct_d")" "90" \
        "Soma dos Xmx das ${qtd_jvm} JVMs ($(fmt_kib "$soma_xmx")) é $(fmt_decimos "$soma_pct_d")% da RAM: overcommit de heap"
    elif [ "$soma_pct_d" -gt "$LIM_XMX_RAM_ATENCAO" ]; then
      registrar_alerta 1 "soma_xmx_ram_pct" "$(json_decimos "$soma_pct_d")" "70" \
        "Soma dos Xmx das ${qtd_jvm} JVMs ($(fmt_kib "$soma_xmx")) é $(fmt_decimos "$soma_pct_d")% da RAM"
    fi
  fi

  # Processos em D/Z, TIME-WAIT, NTP
  if [ "$DIAG_PROC_D" -gt 5 ]; then
    registrar_alerta 2 "processos_estado_d" "$DIAG_PROC_D" "5" \
      "${DIAG_PROC_D} processos em estado D (espera de IO; possível disco/NFS travado)"
  elif [ "$DIAG_PROC_D" -ge 2 ]; then
    registrar_alerta 1 "processos_estado_d" "$DIAG_PROC_D" "2" \
      "${DIAG_PROC_D} processos em estado D (espera de IO)"
  fi
  if [ "$DIAG_PROC_Z" -gt 10 ]; then
    registrar_alerta 2 "processos_zumbi" "$DIAG_PROC_Z" "10" \
      "${DIAG_PROC_Z} processos zumbi (processo pai não colhe os filhos)"
  elif [ "$DIAG_PROC_Z" -ge 1 ]; then
    registrar_alerta 1 "processos_zumbi" "$DIAG_PROC_Z" "1" \
      "${DIAG_PROC_Z} processo(s) zumbi"
  fi
  if [ "$DIAG_GATEWAY" -eq 0 ] && [ "${#REDE_LINHAS[@]}" -gt 0 ]; then
    local tem_iface_up=0
    for linha in "${REDE_LINHAS[@]}"; do
      IFS="$(printf '\t')" read -r -a c <<< "$linha"
      [ "${c[1]}" = "up" ] && tem_iface_up=1
    done
    if [ "$tem_iface_up" -eq 1 ]; then
      registrar_alerta 1 "gateway_ipv4_ausente" "0" "1" \
        "Gateway IPv4 padrão não encontrado (interface ativa sem rota padrão)"
    fi
  fi
  if [ "$DIAG_TCP_TIMEWAIT" -ge "$LIM_TIMEWAIT_ATENCAO" ]; then
    registrar_alerta 1 "tcp_time_wait" "$DIAG_TCP_TIMEWAIT" "$LIM_TIMEWAIT_ATENCAO" \
      "${DIAG_TCP_TIMEWAIT} conexões TCP em TIME-WAIT"
  fi
  if [ "$DIAG_NTP" = "no" ]; then
    registrar_alerta 1 "ntp_sincronizado" "0" "1" \
      "Relógio sem sincronização NTP (logs e certificados podem sofrer)"
  fi

  # Notas de contexto (não pioram o semáforo)
  if [ "$IS_ROOT" -eq 0 ]; then
    registrar_nota "Executado sem root: OOM, FDs e detalhes de processos de outros usuários podem estar incompletos."
  fi
  if [ "$DIAG_CONTAINER" -eq 1 ]; then
    registrar_nota "Ambiente parece container: CPU/memória podem refletir o host, não só este container."
  fi
  if [ "$DIAG_UPTIME_SEG" -ge 0 ] && [ "$DIAG_UPTIME_SEG" -lt 3600 ]; then
    registrar_nota "Servidor reiniciou há pouco ($(fmt_duracao "$DIAG_UPTIME_SEG")): métricas ainda podem estar se acomodando."
  fi
  if [ "${#IND_COLETA[@]}" -gt 0 ]; then
    registrar_nota "Diagnóstico parcial: ${#IND_COLETA[@]} coleta(s) indisponível(is) — ver seção 9."
  fi
}

# --- Apresentação: largura, quebra de linha e nomes amigáveis -----------------
# Só apresentação: nada aqui coleta dado novo nem altera o servidor.

# Largura útil do terminal: COLUMNS, senão tput; piso 80, teto 120.
detectar_largura() {
  local cols="${COLUMNS:-}"
  # Só dígitos e poucos: COLUMNS malformado (texto, sinal, zeros à
  # esquerda, número gigante) não pode travar nem sujar o stderr.
  case "$cols" in ''|*[!0-9]*|???????*) cols="" ;; esac
  if [ -z "$cols" ] && [ -t 1 ] && tem_comando tput; then
    cols=$(tput cols 2>/dev/null)
    case "$cols" in ''|*[!0-9]*|???????*) cols="" ;; esac
  fi
  [ -z "$cols" ] && cols=100
  cols=$((10#$cols))
  [ "$cols" -lt 80 ] && cols=80
  [ "$cols" -gt 120 ] && cols=120
  LARGURA="$cols"
}

repetir_char() {  # repetir_char <char> <n>
  local i s=""
  for ((i=0; i<$2; i++)); do s="${s}$1"; done
  printf '%s' "$s"
}
linha_separadora() {  # linha_separadora [forte]
  local ch
  if [ "${1:-}" = "forte" ]; then
    if [ "$USAR_UTF8" -eq 1 ]; then ch="═"; else ch="="; fi
  else
    if [ "$USAR_UTF8" -eq 1 ]; then ch="─"; else ch="-"; fi
  fi
  repetir_char "$ch" "$LARGURA"
  printf '\n'
}

# Imprime texto quebrando na largura do terminal, com prefixo na primeira
# linha e prefixo de continuação nas demais. Palavra maior que a linha
# (ex.: hostname longo) é cortada na marra, sem estourar a largura.
# 4º argumento opcional: caracteres invisíveis (ANSI) no prefixo inicial.
imprimir_quebrado() {  # imprimir_quebrado <prefixo> <texto> [continuacao] [invisiveis]
  local prefixo="$1" texto="$2" cont="${3:-$1}" invisiveis="${4:-0}"
  local atual="$prefixo" desconto="$invisiveis" tem=0 palavra cabe espaco
  local -a palavras=()
  read -r -a palavras <<< "$texto"
  if [ "${#palavras[@]}" -eq 0 ]; then
    printf '%s\n' "${prefixo% }"
    return 0
  fi
  for palavra in "${palavras[@]}"; do
    while [ -n "$palavra" ]; do
      espaco=0; [ "$tem" -eq 1 ] && espaco=1
      if [ $(( ${#atual} - desconto + espaco + ${#palavra} )) -le "$LARGURA" ]; then
        [ "$tem" -eq 1 ] && atual="${atual} "
        atual="${atual}${palavra}"
        tem=1
        palavra=""
      elif [ "$tem" -eq 1 ]; then
        printf '%s\n' "$atual"
        atual="$cont"; desconto=0; tem=0
      else
        cabe=$(( LARGURA - ( ${#atual} - desconto ) ))
        [ "$cabe" -lt 1 ] && cabe=1
        # Palavra longa (hostname/caminho): prefere quebrar num separador
        # (. - / _) entre 40% e 85% do espaço, em vez de cortar no meio.
        local corte="$cabe" k ch
        for ((k = cabe * 85 / 100; k >= cabe * 40 / 100 && k >= 1; k--)); do
          ch="${palavra:$((k-1)):1}"
          case "$ch" in .|-|/|_) corte="$k"; break ;; esac
        done
        printf '%s%s\n' "$atual" "${palavra:0:$corte}"
        palavra="${palavra:$corte}"
        atual="$cont"; desconto=0; tem=0
      fi
    done
  done
  [ "$tem" -eq 1 ] && printf '%s\n' "$atual"
  return 0
}

# Linha "Rótulo    valor..." com valor quebrado e alinhado sob o valor.
campo() {  # campo <rotulo> <valor>
  # Padding manual por caracteres: printf %-18s conta bytes e desalinharia
  # rótulos com acento (Virtualização, Configuração...).
  local espacos prefixo cont
  local n=$(( 18 - ${#1} )); [ "$n" -lt 1 ] && n=1
  printf -v espacos '%*s' "$n" ""
  prefixo="  $1$espacos "
  printf -v cont '%21s' ""
  imprimir_quebrado "$prefixo" "$2" "$cont"
}

# Imprime texto alinhado à esquerda em <largura> colunas (por caracteres).
alinha_esq() {  # alinha_esq <texto> <largura>
  local n=$(( $2 - ${#1} )); [ "$n" -lt 0 ] && n=0
  printf '%s%*s' "$1" "$n" ""
}

# Rótulo de nível para tabela/veredito: sempre textual, cor opcional.
rotulo_curto() {  # rotulo_curto <nivel>
  local texto
  case "$1" in 2) texto="CRÍTICO" ;; 1) texto="ATENÇÃO" ;; *) texto="OK" ;; esac
  colorir "$1" "[$texto]"
}

# Nome amigável das aplicações, distinguindo instâncias do mesmo tipo.
# Inferência só por porta conhecida (Fluig principal x realtime); sem
# porta conhecida, numera as instâncias. Não usa linha de comando.
tem_porta() {  # tem_porta <lista-csv> <porta>
  case ",$1," in *",$2,"*) return 0 ;; *) return 1 ;; esac
}
nomear_aplicacoes() {
  local linha i j
  local -a c=() nomes=() tipos=() ordens=()
  declare -A total_por_tipo=() ordem_por_tipo=() uso_nome=()
  for linha in "${APPS_LINHAS[@]}"; do
    IFS="$(printf '\t')" read -r -a c <<< "$linha"
    total_por_tipo[${c[0]}]=$(( ${total_por_tipo[${c[0]}]:-0} + 1 ))
  done
  for linha in "${APPS_LINHAS[@]}"; do
    IFS="$(printf '\t')" read -r -a c <<< "$linha"
    local tipo="${c[0]}" portas="${c[15]}" nome=""
    ordem_por_tipo[$tipo]=$(( ${ordem_por_tipo[$tipo]:-0} + 1 ))
    ordens+=("${ordem_por_tipo[$tipo]}")
    tipos+=("$tipo")
    case "$tipo" in
      fluig|wildfly)
        local base="Fluig"; [ "$tipo" = "wildfly" ] && base="WildFly"
        if tem_porta "$portas" 8888 && ! tem_porta "$portas" 8983 \
           && ! tem_porta "$portas" 8080 && ! tem_porta "$portas" 8443; then
          nome="$base realtime"
        elif tem_porta "$portas" 8983 || tem_porta "$portas" 8080 \
             || tem_porta "$portas" 8443 || tem_porta "$portas" 80 \
             || tem_porta "$portas" 443; then
          nome="$base principal"
        else
          nome="$base"
        fi
        ;;
      protheus) nome="Protheus" ;;
      jvm)      nome="JVM (Java)" ;;
      *)        nome="${c[1]}" ;;
    esac
    # Instâncias do mesmo tipo sem papel conhecido: numerar.
    if [ "${total_por_tipo[$tipo]}" -gt 1 ]; then
      case "$nome" in
        *" principal"|*" realtime") ;;
        *) nome="$nome instância ${ordem_por_tipo[$tipo]}" ;;
      esac
    fi
    nomes+=("$nome")
    uso_nome["$tipo|$nome"]=$(( ${uso_nome["$tipo|$nome"]:-0} + 1 ))
  done
  # Papel repetido (ex.: dois "principal"): desambiguar com o número.
  for i in "${!nomes[@]}"; do
    if [ "${uso_nome["${tipos[$i]}|${nomes[$i]}"]:-0}" -gt 1 ]; then
      nomes[$i]="${nomes[$i]} (instância ${ordens[$i]})"
    fi
  done
  # Reescreve só o campo do rótulo (índice 1) de cada linha.
  local -a novas=()
  for i in "${!APPS_LINHAS[@]}"; do
    IFS="$(printf '\t')" read -r -a c <<< "${APPS_LINHAS[$i]}"
    c[1]="${nomes[$i]}"
    local nova="${c[0]}"
    for j in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16; do
      nova="${nova}$(printf '\t')${c[$j]:--}"
    done
    novas+=("$nova")
  done
  APPS_LINHAS=("${novas[@]}")
}

# Aplicação principal para o veredito: Fluig/WildFly/Protheus de maior RSS
# (APPS_LINHAS já vem ordenado por RSS); senão a primeira da lista.
linha_aplicacao_principal() {
  local linha
  local -a c=()
  # Primeiro quem tem papel "principal"; depois Fluig/WildFly/Protheus.
  for linha in "${APPS_LINHAS[@]}"; do
    IFS="$(printf '\t')" read -r -a c <<< "$linha"
    case "${c[1]}" in *" principal"*) printf '%s' "$linha"; return 0 ;; esac
  done
  for linha in "${APPS_LINHAS[@]}"; do
    IFS="$(printf '\t')" read -r -a c <<< "$linha"
    case "${c[0]}" in fluig|wildfly|protheus) printf '%s' "$linha"; return 0 ;; esac
  done
  [ "${#APPS_LINHAS[@]}" -gt 0 ] && printf '%s' "${APPS_LINHAS[0]}"
  return 0
}
# Índices das aplicações na ordem de exibição: "principal" primeiro.
indices_apps_exibicao() {
  local i passe
  local -a c=()
  for passe in 1 2; do
    for i in "${!APPS_LINHAS[@]}"; do
      IFS="$(printf '\t')" read -r -a c <<< "${APPS_LINHAS[$i]}"
      case "${c[1]}" in
        *" principal"*) [ "$passe" -eq 1 ] && printf '%s ' "$i" ;;
        *)              [ "$passe" -eq 2 ] && printf '%s ' "$i" ;;
      esac
    done
  done
}
descricao_aplicacao() {  # descricao_aplicacao <linha-de-app>
  local -a c=()
  IFS="$(printf '\t')" read -r -a c <<< "$1"
  local portas_txt=""
  [ "${c[15]}" != "-" ] && portas_txt=", porta(s) ${c[15]}"
  printf '%s no ar (PID %s%s, há %s, RSS %s)' \
    "${c[1]}" "${c[2]}" "$portas_txt" "$(fmt_duracao "${c[4]}")" "$(fmt_kib "${c[6]}")"
}


# Próximos passos de investigação (somente leitura), derivados dos alertas
proximos_passos() {
  local -a passos=()
  local i metrica
  for i in "${!AL_METRICA[@]}"; do
    metrica="${AL_METRICA[$i]}"
    case "$metrica" in
      disco_uso_pct|inode_uso_pct|apagados_abertos_kib)
        if [ "$MODO" = "completo" ]; then
          passos+=("Disco: conferir maiores diretórios e apagados-ainda-abertos na seção 4 e os logs da aplicação antes de qualquer limpeza.")
        else
          passos+=("Disco: rodar com --completo para ver maiores diretórios e apagados-ainda-abertos; conferir logs da aplicação antes de qualquer limpeza.")
        fi ;;
      oom_24h|oom_7d|memoria_disponivel_pct|swap_uso_pct|psi_memoria*)
        passos+=("Memória: cruzar o horário do OOM/pressão com a queda relatada e comparar Xmx + RSS da JVM com a RAM total.") ;;
      cpu_steal_pct)
        passos+=("Steal alto: acionar infraestrutura/hipervisor — não é a aplicação, é o host da VM.") ;;
      cpu_iowait_pct|psi_io*|processos_estado_d)
        passos+=("IO: se houver iostat, observar 'iostat -xz 1 3' (await/%util) e checar montagens de rede (NFS).") ;;
      cpu_uso_pct|load1_por_nucleo|psi_cpu*)
        passos+=("CPU: acompanhar o maior consumidor da seção 5 por alguns minutos (ex.: top/htop somente leitura, se existirem).") ;;
      xmx_*|soma_xmx_ram_pct|jvm_max_open_files)
        passos+=("JVM: revisar dimensionamento de heap/limites com a documentação do produto antes de alterar qualquer configuração.") ;;
      servicos_falhos)
        passos+=("Serviços: ler o status/log da unidade falha (systemctl status / journalctl) para achar a causa, sem reiniciar no escuro.") ;;
    esac
  done
  # Remove duplicados mantendo a ordem, no máximo 4
  local -a unicos=()
  local p q repetido
  for p in "${passos[@]}"; do
    repetido=0
    for q in "${unicos[@]}"; do [ "$p" = "$q" ] && repetido=1; done
    [ "$repetido" -eq 0 ] && unicos+=("$p")
    [ "${#unicos[@]}" -ge 4 ] && break
  done
  if [ "${#unicos[@]}" -eq 0 ]; then
    unicos+=("Nenhum alerta nos limiares: se a lentidão foi passageira, esta foto não mostra o passado — seria preciso histórico (atop/sysstat) instalado previamente.")
    unicos+=("Repetir a coleta no momento do sintoma para comparar.")
  fi
  printf '%s\n' "${unicos[@]}"
}

# --- Apresentação: configurações do Fluig (domain.xml) ---------------------------
fluig_sim_nao() {
  case "$1" in 1) printf 'sim' ;; 0) printf 'não' ;; *) printf -- '-' ;; esac
}
fmt_segundos_config() {  # 300 -> "300 s (5 min)"; 0 -> sem limite definido
  local seg="$1"
  fluig_numero_seguro "$seg" && [ "$seg" != "-" ] || { printf 'não informado'; return; }
  if [ "$seg" -eq 0 ]; then printf '0 s (sem limite definido)'
  elif [ "$seg" -ge 3600 ] && [ $(( seg % 3600 )) -eq 0 ]; then
    printf '%s s (%s h)' "$seg" $(( seg / 3600 ))
  elif [ "$seg" -ge 120 ] && [ $(( seg % 60 )) -eq 0 ]; then
    printf '%s s (%s min)' "$seg" $(( seg / 60 ))
  else printf '%s s' "$seg"; fi
}
fmt_ms_config() {
  local ms="$1"
  fluig_numero_seguro "$ms" && [ "$ms" != "-" ] || { printf 'não informado'; return; }
  if [ "$ms" -ge 1000 ] && [ $(( ms % 1000 )) -eq 0 ]; then
    fmt_segundos_config $(( ms / 1000 ))
  else printf '%s ms' "$ms"; fi
}
fmt_bytes_config() {
  if [ "$1" = "-1" ]; then printf 'sem limite (-1)'
  elif fluig_numero_seguro "$1" && [ "$1" != "-" ]; then fmt_bytes "$1"
  else printf 'não informado'; fi
}
fluig_origem_texto() {
  case "$DIAG_FLUIG_ORIGEM" in
    padrao) printf 'caminho padrão' ;;
    descoberto) printf 'caminho equivalente conhecido' ;;
    variavel_ambiente) printf 'caminho informado em DIAG_FLUIG_DOMAIN_XML' ;;
    processo) printf 'caminho derivado do processo Fluig' ;;
    jboss_home) printf 'caminho derivado de JBOSS_HOME' ;;
    *) printf 'origem não informada' ;;
  esac
}
fluig_caminho_exibicao() {
  local padrao="/app/fluig/appserver/domain/configuration/domain.xml"
  if [ "$ANONIMO" -eq 1 ] && [ "$DIAG_FLUIG_CAMINHO" != "$padrao" ]; then
    printf 'oculto (modo anônimo)'
  else
    truncar_meio "$(sanitizar_caminho_exibicao "$DIAG_FLUIG_CAMINHO")" $(( LARGURA - 24 ))
  fi
}
# Descrição curta e segura de um datasource (nome só se genérico).
fluig_ds_descricao() {  # tipo perfil nome nome_omitido jndi jndi_omitido driver habilitado
  local texto
  case "$1" in
    xa-datasource) texto="Datasource XA" ;;
    connection-definition) texto="Conexão de resource adapter" ;;
    *) texto="Datasource" ;;
  esac
  if [ "$3" != "-" ]; then texto="$texto $3"
  elif [ "$4" = "1" ]; then texto="$texto presente (nome omitido por segurança)"
  elif [ "$5" != "-" ]; then texto="$texto $5"
  else texto="$texto presente"; fi
  [ "$2" != "-" ] && texto="$texto · perfil $2"
  [ "$7" != "-" ] && texto="$texto · banco $7"
  case "$8" in 1) texto="$texto · ligado" ;; 0) texto="$texto · desligado" ;; esac
  printf '%s' "$texto"
}
fluig_thread_rotulo() {  # origem nome
  local texto
  case "$1" in
    io_worker) texto="Atendimento web (worker IO)" ;;
    ejb) texto="Pool de threads EJB" ;;
    threads) texto="Pool de threads" ;;
    jca_curto) texto="Trabalho interno curto (JCA)" ;;
    jca_longo) texto="Trabalho interno longo (JCA)" ;;
    ejb_instancias) texto="Pool de instâncias EJB" ;;
    ejb_padrao) texto="Tamanho padrão do pool EJB" ;;
    *) texto="Pool de threads" ;;
  esac
  [ "$2" != "-" ] && texto="$texto $2"
  printf '%s' "$texto"
}

mostrar_secao_fluig_domain() {
  local linha i mostrados partes
  local -a c=() d=()
  titulo_secao "7) CONFIGURAÇÕES DO FLUIG (domain.xml)"
  imprimir_quebrado "  " "Limites configurados do Fluig (banco, tempo de espera e atendimento web). É configuração, não uso ao vivo; senha, usuário e endereço do banco nunca são mostrados." "  "

  if [ "$DIAG_FLUIG_STATUS" != "ok" ]; then
    case "$DIAG_FLUIG_STATUS" in
      ausente)
        if [ "$DIAG_FLUIG_ORIGEM" = "variavel_ambiente" ]; then
          if [ "$ANONIMO" -eq 1 ]; then
            campo "Arquivo" "não encontrado no caminho informado em DIAG_FLUIG_DOMAIN_XML (caminho oculto)"
          else
            campo "Arquivo" "não encontrado em $(truncar_meio "$(sanitizar_caminho_exibicao "$DIAG_FLUIG_TENTADO")" $(( LARGURA - 36 )))"
          fi
        else
          campo "Arquivo" "não encontrado no caminho padrão nem nos equivalentes conhecidos"
        fi
        imprimir_quebrado "    • " "Ressalva: $DIAG_FLUIG_RESSALVA Isso não piora o veredito." "      "
        imprimir_quebrado "    • " "Se o Fluig estiver em outro caminho, rode com DIAG_FLUIG_DOMAIN_XML=/caminho/do/domain.xml antes do comando." "      "
        ;;
      ilegivel)
        campo "Arquivo" "$(fluig_caminho_exibicao) ($(fluig_origem_texto))"
        imprimir_quebrado "    • " "Ressalva: $DIAG_FLUIG_RESSALVA Isso não piora o veredito." "      "
        if [ "$DIAG_FLUIG_MOTIVO" = "sem_permissao" ]; then
          imprimir_quebrado "    • " "Se fizer sentido, rode com sudo para ler o arquivo; o script não pede senha." "      "
        fi
        ;;
      *)
        campo "Arquivo" "$(fluig_caminho_exibicao) ($(fluig_origem_texto))"
        imprimir_quebrado "    • " "Ressalva: $DIAG_FLUIG_RESSALVA Isso não piora o veredito." "      "
        ;;
    esac
    return 0
  fi

  campo "Arquivo" "$(fluig_caminho_exibicao) ($(fluig_origem_texto))"
  [ -n "$DIAG_FLUIG_RESSALVA" ] && \
    imprimir_quebrado "    • " "Ressalva: $DIAG_FLUIG_RESSALVA" "      "

  if [ "$MODO" != "completo" ]; then
    # Rápido: o essencial em poucas linhas, sem poluir o veredito.
    if [ "${#FLUIG_DS_LINHAS[@]}" -eq 0 ]; then
      campo "Banco (pool)" "nenhum datasource reconhecido no arquivo"
    else
      mostrados=0
      for linha in "${FLUIG_DS_LINHAS[@]}"; do
        [ "$mostrados" -ge 3 ] && break
        IFS="$(printf '\t')" read -r -a c <<< "$linha"
        partes="$(fluig_ds_descricao "${c[1]}" "${c[2]}" "${c[3]}" "${c[4]}" "${c[5]}" "${c[6]}" "${c[7]}" "${c[8]}")"
        if [ "${c[10]}" != "-" ] || [ "${c[11]}" != "-" ]; then
          partes="$partes · conexões mín. $([ "${c[10]}" != "-" ] && printf '%s' "${c[10]}" || printf '?') / máx. $([ "${c[11]}" != "-" ] && printf '%s' "${c[11]}" || printf '?')"
        else
          partes="$partes · pool não informado"
        fi
        if [ "$mostrados" -eq 0 ]; then campo "Banco (pool)" "$partes"
        else imprimir_quebrado "                     " "$partes" "                     "; fi
        mostrados=$(( mostrados + 1 ))
      done
      if [ "$DIAG_FLUIG_DS_TOTAL" -gt "$mostrados" ]; then
        imprimir_quebrado "                     " "… e mais $(( DIAG_FLUIG_DS_TOTAL - mostrados )) datasource(s) — rode com --completo." "                     "
      fi
    fi
    if [ "$DIAG_FLUIG_TX_TIMEOUT_SEG" -ge 0 ]; then
      campo "Transação" "tempo máximo padrão de $(fmt_segundos_config "$DIAG_FLUIG_TX_TIMEOUT_SEG")"
    else
      campo "Transação" "tempo máximo padrão não informado no arquivo"
    fi
    partes=""
    for linha in "${FLUIG_THREAD_LINHAS[@]}"; do
      IFS="$(printf '\t')" read -r -a c <<< "$linha"
      if [ "${c[1]}" = "io_worker" ]; then
        [ "${c[5]}" != "-" ] && partes="threads de atendimento até ${c[5]}"
        if [ "${c[3]}" != "-" ]; then
          partes="${partes:+$partes · }threads de IO ${c[3]}"
        fi
        break
      fi
    done
    for linha in "${FLUIG_LISTENER_LINHAS[@]}"; do
      IFS="$(printf '\t')" read -r -a c <<< "$linha"
      if [ "${c[1]}" = "http" ] && [ "${c[4]}" != "-" ]; then
        partes="${partes:+$partes · }envio máximo HTTP $(fmt_bytes_config "${c[4]}")"
        break
      fi
    done
    campo "Servidor web" "${partes:-limites não informados no arquivo}"
    partes=""
    for linha in "${FLUIG_JVM_LINHAS[@]}"; do
      IFS="$(printf '\t')" read -r -a c <<< "$linha"
      if [ "${c[4]}" != "-" ]; then
        partes="heap máximo configurado $(fmt_kib "${c[4]}")"
      elif [ "${c[8]}" != "-" ]; then
        partes="heap máximo configurado $(fmt_kib "${c[8]}") (opção -Xmx)"
      fi
      if [ -n "$partes" ]; then
        [ "${c[1]}" != "-" ] && partes="$partes · grupo ${c[1]}"
        break
      fi
    done
    campo "Memória (arquivo)" "${partes:-heap não informado no arquivo (processo na seção 6)}"
    return 0
  fi

  # Completo: grupos com explicação curta e todos os campos seguros.
  imprimir_quebrado "  " "Banco de dados — pool de conexões (conexões prontas para o Fluig usar, sem abrir uma nova a cada acesso):" "  "
  if [ "${#FLUIG_DS_LINHAS[@]}" -eq 0 ]; then
    imprimir_quebrado "    • " "Nenhum datasource reconhecido no arquivo." "      "
  else
    for linha in "${FLUIG_DS_LINHAS[@]}"; do
      IFS="$(printf '\t')" read -r -a c <<< "$linha"
      imprimir_quebrado "    • " "$(fluig_ds_descricao "${c[1]}" "${c[2]}" "${c[3]}" "${c[4]}" "${c[5]}" "${c[6]}" "${c[7]}" "${c[8]}")" "      "
      partes=""
      [ "${c[10]}" != "-" ] && partes="mínimo ${c[10]}"
      [ "${c[11]}" != "-" ] && partes="${partes:+$partes · }máximo ${c[11]}"
      [ "${c[12]}" != "-" ] && partes="${partes:+$partes · }inicial ${c[12]}"
      [ "${c[13]}" != "-" ] && partes="${partes:+$partes · }preparar na subida: $(fluig_sim_nao "${c[13]}")"
      [ "${c[14]}" != "-" ] && partes="${partes:+$partes · }mínimo estrito: $(fluig_sim_nao "${c[14]}")"
      [ "${c[15]}" != "-" ] && partes="${partes:+$partes · }limpeza do pool: ${c[15]}"
      [ -n "$partes" ] && imprimir_quebrado "      " "Conexões: $partes" "      "
      partes=""
      [ "${c[16]}" != "-" ] && partes="espera por conexão livre até $(fmt_ms_config "${c[16]}")"
      [ "${c[17]}" != "-" ] && partes="${partes:+$partes · }conexão ociosa fecha após ${c[17]} min"
      [ "${c[18]}" != "-" ] && partes="${partes:+$partes · }consulta até $(fmt_segundos_config "${c[18]}")"
      [ "${c[19]}" != "-" ] && partes="${partes:+$partes · }novas tentativas: ${c[19]}"
      [ "${c[20]}" != "-" ] && partes="${partes:+$partes · }espera entre tentativas: $(fmt_ms_config "${c[20]}")"
      [ "${c[21]}" != "-" ] && partes="${partes:+$partes · }timeout XA: $(fmt_segundos_config "${c[21]}")"
      [ -n "$partes" ] && imprimir_quebrado "      " "Tempos de espera: $partes" "      "
      partes=""
      [ "${c[22]}" != "-" ] && partes="validação em segundo plano: $(fluig_sim_nao "${c[22]}")"
      [ "${c[23]}" != "-" ] && partes="${partes:+$partes · }a cada $(fmt_ms_config "${c[23]}")"
      [ "${c[24]}" != "-" ] && partes="${partes:+$partes · }validar ao entregar: $(fluig_sim_nao "${c[24]}")"
      [ "${c[25]}" != "-" ] && partes="${partes:+$partes · }falha rápida: $(fluig_sim_nao "${c[25]}")"
      [ -n "$partes" ] && imprimir_quebrado "      " "Saúde da conexão: $partes" "      "
      partes=""
      [ "${c[26]}" != "-" ] && partes="cache de consultas preparadas: ${c[26]}"
      [ "${c[27]}" != "-" ] && partes="${partes:+$partes · }compartilhar consultas: $(fluig_sim_nao "${c[27]}")"
      [ "${c[28]}" != "-" ] && partes="${partes:+$partes · }rastrear consultas: ${c[28]}"
      [ "${c[29]}" != "-" ] && partes="${partes:+$partes · }isolamento: ${c[29]}"
      [ "${c[9]}" != "-" ] && partes="${partes:+$partes · }participa de transação (JTA): $(fluig_sim_nao "${c[9]}")"
      [ -n "$partes" ] && imprimir_quebrado "      " "Detalhes: $partes" "      "
      if [ "${c[5]}" != "-" ]; then
        imprimir_quebrado "      " "Nome interno (JNDI): ${c[5]}" "      "
      elif [ "${c[6]}" = "1" ]; then
        imprimir_quebrado "      " "Nome interno (JNDI) presente, omitido por segurança." "      "
      fi
    done
    if [ "$DIAG_FLUIG_DS_TOTAL" -gt "${#FLUIG_DS_LINHAS[@]}" ]; then
      imprimir_quebrado "    • " "… e mais $(( DIAG_FLUIG_DS_TOTAL - ${#FLUIG_DS_LINHAS[@]} )) datasource(s) além do limite de exibição." "      "
    fi
  fi

  imprimir_quebrado "  " "Transação — tempo máximo de uma operação no banco antes de ser cancelada:" "  "
  if [ "$DIAG_FLUIG_TX_TIMEOUT_SEG" -ge 0 ] || [ "$DIAG_FLUIG_TX_ESTATISTICAS" -ge 0 ]; then
    partes=""
    [ "$DIAG_FLUIG_TX_TIMEOUT_SEG" -ge 0 ] && \
      partes="tempo máximo padrão de $(fmt_segundos_config "$DIAG_FLUIG_TX_TIMEOUT_SEG")"
    [ "$DIAG_FLUIG_TX_ESTATISTICAS" -ge 0 ] && \
      partes="${partes:+$partes · }estatísticas: $(fluig_sim_nao "$DIAG_FLUIG_TX_ESTATISTICAS")"
    imprimir_quebrado "    • " "$partes" "      "
  else
    imprimir_quebrado "    • " "Não informado no arquivo." "      "
  fi

  imprimir_quebrado "  " "Servidor web — quem atende os acessos ao Fluig e os limites de cada pedido:" "  "
  if [ "${#FLUIG_LISTENER_LINHAS[@]}" -eq 0 ] && [ "${#FLUIG_SERVLET_LINHAS[@]}" -eq 0 ] \
     && [ "${#FLUIG_BCACHE_LINHAS[@]}" -eq 0 ] && [ "${#FLUIG_SOCKET_LINHAS[@]}" -eq 0 ]; then
    imprimir_quebrado "    • " "Limites do servidor web não informados no arquivo." "      "
  else
    for linha in "${FLUIG_LISTENER_LINHAS[@]}"; do
      IFS="$(printf '\t')" read -r -a c <<< "$linha"
      partes="$(printf '%s' "${c[1]}" | tr 'a-z' 'A-Z')"
      [ "${c[2]}" != "-" ] && partes="$partes (${c[2]})"
      if [ "${c[3]}" != "-" ]; then
        for i in "${!FLUIG_SOCKET_LINHAS[@]}"; do
          IFS="$(printf '\t')" read -r -a d <<< "${FLUIG_SOCKET_LINHAS[$i]}"
          if [ "${d[1]}" = "${c[3]}" ] && [ "${d[2]}" != "-" ]; then
            partes="$partes · porta configurada ${d[2]}"
            break
          fi
        done
      fi
      [ "${c[4]}" != "-" ] && partes="$partes · envio máximo $(fmt_bytes_config "${c[4]}")"
      [ "${c[5]}" != "-" ] && partes="$partes · cabeçalho máximo $(fmt_bytes_config "${c[5]}")"
      [ "${c[6]}" != "-" ] && partes="$partes · máx. cabeçalhos ${c[6]}"
      [ "${c[7]}" != "-" ] && partes="$partes · máx. parâmetros ${c[7]}"
      [ "${c[8]}" != "-" ] && partes="$partes · máx. cookies ${c[8]}"
      [ "${c[9]}" != "-" ] && partes="$partes · máx. conexões $([ "${c[9]}" = "-1" ] && printf 'sem limite (-1)' || printf '%s' "${c[9]}")"
      [ "${c[10]}" != "-" ] && partes="$partes · worker ${c[10]}"
      [ "${c[11]}" != "-" ] && partes="$partes · buffer-pool ${c[11]}"
      imprimir_quebrado "    • " "$partes" "      "
    done
    if [ "$DIAG_FLUIG_LISTENER_TOTAL" -gt "${#FLUIG_LISTENER_LINHAS[@]}" ]; then
      imprimir_quebrado "    • " "… e mais $(( DIAG_FLUIG_LISTENER_TOTAL - ${#FLUIG_LISTENER_LINHAS[@]} )) listener(s) além do limite de exibição." "      "
    fi
    for linha in "${FLUIG_SERVLET_LINHAS[@]}"; do
      IFS="$(printf '\t')" read -r -a c <<< "$linha"
      partes="Sessões do usuário"
      [ "${c[1]}" != "-" ] && partes="$partes (${c[1]})"
      [ "${c[2]}" != "-" ] && partes="$partes · expira após ${c[2]} min sem uso"
      [ "${c[3]}" != "-" ] && partes="$partes · máx. sessões $([ "${c[3]}" = "-1" ] && printf 'sem limite (-1)' || printf '%s' "${c[3]}")"
      imprimir_quebrado "    • " "$partes" "      "
    done
    for linha in "${FLUIG_BCACHE_LINHAS[@]}"; do
      IFS="$(printf '\t')" read -r -a c <<< "$linha"
      partes="Cache de buffers web"
      [ "${c[1]}" != "-" ] && partes="$partes (${c[1]})"
      [ "${c[2]}" != "-" ] && partes="$partes · buffer de $(fmt_bytes_config "${c[2]}")"
      [ "${c[3]}" != "-" ] && partes="$partes · buffers por região ${c[3]}"
      [ "${c[4]}" != "-" ] && partes="$partes · máx. regiões ${c[4]}"
      imprimir_quebrado "    • " "$partes" "      "
    done
    # Portas configuradas, sem duplicar nome+porta entre grupos.
    partes=""
    local vistas=" "
    for linha in "${FLUIG_SOCKET_LINHAS[@]}"; do
      IFS="$(printf '\t')" read -r -a c <<< "$linha"
      [ "${c[2]}" != "-" ] || continue
      case "$vistas" in *" ${c[1]}=${c[2]} "*) continue ;; esac
      vistas="$vistas${c[1]}=${c[2]} "
      partes="${partes:+$partes · }${c[1]} ${c[2]}"
    done
    [ -n "$partes" ] && imprimir_quebrado "    • " "Portas configuradas: $partes" "      "
  fi

  imprimir_quebrado "  " "Threads internas — quantas tarefas o servidor consegue tocar ao mesmo tempo:" "  "
  if [ "${#FLUIG_THREAD_LINHAS[@]}" -eq 0 ] && [ "${#FLUIG_BPOOL_LINHAS[@]}" -eq 0 ]; then
    imprimir_quebrado "    • " "Limites de threads não informados no arquivo." "      "
  else
    for linha in "${FLUIG_THREAD_LINHAS[@]}"; do
      IFS="$(printf '\t')" read -r -a c <<< "$linha"
      partes="$(fluig_thread_rotulo "${c[1]}" "${c[2]}")"
      [ "${c[3]}" != "-" ] && partes="$partes · threads de IO ${c[3]}"
      [ "${c[4]}" != "-" ] && partes="$partes · núcleo ${c[4]}"
      if [ "${c[5]}" != "-" ]; then
        if [ "${c[1]}" = "ejb_padrao" ]; then partes="$partes · tamanho ${c[5]}"
        else partes="$partes · máximo ${c[5]}"; fi
      fi
      [ "${c[6]}" != "-" ] && partes="$partes · fila ${c[6]}"
      if [ "${c[7]}" != "-" ]; then
        if [ "${c[1]}" = "ejb_instancias" ]; then
          partes="$partes · espera por instância até $(fmt_ms_config "${c[7]}")"
        else
          partes="$partes · thread ociosa fecha após $(fmt_ms_config "${c[7]}")"
        fi
      fi
      [ "${c[8]}" != "-" ] && partes="$partes · pilha por thread $(fmt_bytes_config "${c[8]}")"
      imprimir_quebrado "    • " "$partes" "      "
    done
    if [ "$DIAG_FLUIG_THREADS_TOTAL" -gt "${#FLUIG_THREAD_LINHAS[@]}" ]; then
      imprimir_quebrado "    • " "… e mais $(( DIAG_FLUIG_THREADS_TOTAL - ${#FLUIG_THREAD_LINHAS[@]} )) pool(s) além do limite de exibição." "      "
    fi
    for linha in "${FLUIG_BPOOL_LINHAS[@]}"; do
      IFS="$(printf '\t')" read -r -a c <<< "$linha"
      partes="Buffers de rede (IO)"
      [ "${c[1]}" != "-" ] && partes="$partes (${c[1]})"
      [ "${c[2]}" != "-" ] && partes="$partes · buffer de $(fmt_bytes_config "${c[2]}")"
      [ "${c[3]}" != "-" ] && partes="$partes · buffers por fatia ${c[3]}"
      [ "${c[4]}" != "-" ] && partes="$partes · memória máxima de buffers $(fmt_bytes_config "${c[4]}")"
      [ "${c[5]}" != "-" ] && partes="$partes · memória direta: $(fluig_sim_nao "${c[5]}")"
      imprimir_quebrado "    • " "$partes" "      "
    done
  fi

  imprimir_quebrado "  " "Memória configurada no arquivo — compare com o processo rodando na seção 6 (o que vale é o que subiu):" "  "
  if [ "${#FLUIG_JVM_LINHAS[@]}" -eq 0 ]; then
    imprimir_quebrado "    • " "Heap não informado no arquivo." "      "
  else
    for linha in "${FLUIG_JVM_LINHAS[@]}"; do
      IFS="$(printf '\t')" read -r -a c <<< "$linha"
      partes="Grupo de servidores"
      [ "${c[1]}" != "-" ] && partes="$partes ${c[1]}"
      [ "${c[2]}" != "-" ] && partes="$partes · JVM ${c[2]}"
      imprimir_quebrado "    • " "$partes" "      "
      partes=""
      [ "${c[3]}" != "-" ] && partes="heap inicial $(fmt_kib "${c[3]}")"
      [ "${c[4]}" != "-" ] && partes="${partes:+$partes · }heap máximo $(fmt_kib "${c[4]}")"
      [ "${c[5]}" != "-" ] && partes="${partes:+$partes · }permgen inicial $(fmt_kib "${c[5]}")"
      [ "${c[6]}" != "-" ] && partes="${partes:+$partes · }permgen máximo $(fmt_kib "${c[6]}")"
      [ -n "$partes" ] && imprimir_quebrado "      " "Heap do grupo: $partes" "      "
      partes=""
      [ "${c[7]}" != "-" ] && partes="-Xms $(fmt_kib "${c[7]}")"
      [ "${c[8]}" != "-" ] && partes="${partes:+$partes · }-Xmx $(fmt_kib "${c[8]}")"
      [ "${c[9]}" != "-" ] && partes="${partes:+$partes · }metaspace inicial $(fmt_kib "${c[9]}")"
      [ "${c[10]}" != "-" ] && partes="${partes:+$partes · }metaspace máximo $(fmt_kib "${c[10]}")"
      [ "${c[11]}" != "-" ] && partes="${partes:+$partes · }pilha por thread (-Xss) $(fmt_kib "${c[11]}")"
      [ "${c[12]}" != "-" ] && partes="${partes:+$partes · }memória direta máxima $(fmt_kib "${c[12]}")"
      [ "${c[13]}" != "-" ] && partes="${partes:+$partes · }GC ${c[13]}"
      [ "${c[14]}" != "-" ] && partes="${partes:+$partes · }pausa máxima do GC $(fmt_ms_config "${c[14]}")"
      [ "${c[15]}" != "-" ] && partes="${partes:+$partes · }início do GC em ${c[15]}% do heap"
      [ -n "$partes" ] && imprimir_quebrado "      " "Opções da JVM: $partes" "      "
      if [ "${c[3]}" = "-" ] && [ "${c[4]}" = "-" ] && [ "${c[7]}" = "-" ] && [ "${c[8]}" = "-" ]; then
        imprimir_quebrado "      " "Heap não informado para este grupo no arquivo." "      "
      fi
    done
    if [ "$DIAG_FLUIG_JVM_TOTAL" -gt "${#FLUIG_JVM_LINHAS[@]}" ]; then
      imprimir_quebrado "    • " "… e mais $(( DIAG_FLUIG_JVM_TOTAL - ${#FLUIG_JVM_LINHAS[@]} )) grupo(s) além do limite de exibição." "      "
    fi
  fi
  imprimir_quebrado "  " "Campos fora da lista branca (senha, usuário, URL de conexão, propriedades) foram descartados na leitura e nunca são exibidos." "  "
  return 0
}

# --- Apresentação: terminal ------------------------------------------------------
# Hierarquia: cabeçalho curto -> VEREDITO (10 segundos) -> RESUMO separando
# atenção de informação -> seções de detalhe. Modo rápido mostra o essencial;
# detalhe técnico secundário só no --completo. Tabelas se adaptam à largura
# do terminal (80 a 120 colunas).
mostrar_terminal() {
  local linha i mostrados limite
  local -a c=()
  local modo_txt="rápido"; [ "$MODO" = "completo" ] && modo_txt="completo"
  local root_txt="sem root"; [ "$IS_ROOT" -eq 1 ] && root_txt="com root"

  # --- Cabeçalho (hostname longo quebra em linha própria, sem estourar) ---
  linha_separadora forte
  if [ "$USAR_COR" -eq 1 ]; then
    printf '\033[1;36m DIAGNÓSTICO DO SERVIDOR — somente leitura\033[0m  v%s\n' "$VERSAO"
  else
    printf ' DIAGNÓSTICO DO SERVIDOR — somente leitura  v%s\n' "$VERSAO"
  fi
  campo "Servidor" "$DIAG_HOSTNAME"
  campo "Coleta" "$DIAG_DATA_TEXTO · modo $modo_txt · $root_txt"
  linha_separadora forte

  # --- Níveis por área, para o veredito ---
  local load1_pn nivel_load=0 nivel_cpu_uso=0 nivel_iowait=0 nivel_steal=0 nivel_cpu=0
  load1_pn=$(load_por_nucleo_c "$DIAG_LOAD1_C")
  if [ "$load1_pn" -gt 100 ]; then nivel_load=2
  elif [ "$load1_pn" -ge 70 ]; then nivel_load=1; fi
  if [ "$DIAG_CPU_USO_D" -ge 0 ]; then
    nivel_cpu_uso=$(nivel_por_pct_alto "$DIAG_CPU_USO_D" "$LIM_CPU_USO_ATENCAO" "$LIM_CPU_USO_CRITICO")
    nivel_iowait=$(nivel_por_pct_alto "$DIAG_CPU_IOWAIT_D" "$LIM_IOWAIT_ATENCAO" "$LIM_IOWAIT_CRITICO")
    nivel_steal=$(nivel_por_pct_alto "$DIAG_CPU_STEAL_D" "$LIM_STEAL_ATENCAO" "$LIM_STEAL_CRITICO")
  fi
  nivel_cpu="$nivel_load"
  [ "$nivel_cpu_uso" -gt "$nivel_cpu" ] && nivel_cpu="$nivel_cpu_uso"
  [ "$nivel_iowait" -gt "$nivel_cpu" ] && nivel_cpu="$nivel_iowait"
  [ "$nivel_steal" -gt "$nivel_cpu" ] && nivel_cpu="$nivel_steal"

  local nivel_mem=0
  if [ "$DIAG_MEM_DISP_D" -ge 0 ]; then
    if [ "$DIAG_MEM_DISP_D" -lt 100 ]; then nivel_mem=2
    elif [ "$DIAG_MEM_DISP_D" -lt 200 ]; then nivel_mem=1; fi
  fi
  if [ "$DIAG_SWAP_TOTAL_KIB" -gt 0 ] && [ "$DIAG_SWAP_USADA_D" -ge 600 ] \
     && { [ "$DIAG_SWAP_IN_DELTA" -gt 0 ] || [ "$DIAG_SWAP_OUT_DELTA" -gt 0 ]; }; then
    nivel_mem=2
  fi

  # Pior disco (maior % de uso; inode pode elevar o nível)
  local pior_montagem="" pior_uso=-1 pior_livre=-1 pior_inode=-1 nivel_disco=0
  for linha in "${DISCOS_LINHAS[@]}"; do
    IFS="$(printf '\t')" read -r -a c <<< "$linha"
    if eh_inteiro "${c[5]}" && [ "${c[5]}" -gt "$pior_uso" ]; then
      pior_uso="${c[5]}"; pior_montagem="${c[0]}"; pior_livre="${c[4]}"; pior_inode="${c[6]}"
    fi
    if eh_inteiro "${c[6]}" && [ "${c[6]}" -ge "$LIM_INODE_CRITICO" ]; then nivel_disco=2
    elif eh_inteiro "${c[6]}" && [ "${c[6]}" -ge "$LIM_INODE_ATENCAO" ] && [ "$nivel_disco" -lt 1 ]; then nivel_disco=1; fi
  done
  if [ "$pior_uso" -ge "$LIM_DISCO_CRITICO" ]; then nivel_disco=2
  elif [ "$pior_uso" -ge "$LIM_DISCO_ATENCAO" ] && [ "$nivel_disco" -lt 1 ]; then nivel_disco=1; fi

  # --- VEREDITO: semáforo + o que importa, legível em 10 segundos ---
  printf ' VEREDITO  %s\n' "$(rotulo_nivel "$PIOR_NIVEL")"
  case "$PIOR_NIVEL" in
    2) imprimir_quebrado "  " "Há sinal crítico provável de incidente agora." "  " ;;
    1) imprimir_quebrado "  " "Há ponto(s) de atenção que podem explicar lentidão." "  " ;;
    *) imprimir_quebrado "  " "Nenhum limiar cruzado nesta foto do momento." "  " ;;
  esac
  if [ "$DIAG_CPU_USO_D" -ge 0 ]; then
    local cpu_txt="uso $(fmt_decimos "$DIAG_CPU_USO_D")% · load $(fmt_centesimos "$load1_pn")/núcleo"
    [ "$nivel_iowait" -gt 0 ] && cpu_txt="$cpu_txt · iowait $(fmt_decimos "$DIAG_CPU_IOWAIT_D")%"
    [ "$nivel_steal" -gt 0 ] && cpu_txt="$cpu_txt · steal $(fmt_decimos "$DIAG_CPU_STEAL_D")%"
    campo "CPU" "$cpu_txt  [$(case "$nivel_cpu" in 2) printf 'CRÍTICO';; 1) printf 'ATENÇÃO';; *) printf 'OK';; esac)]"
  else
    campo "CPU" "uso indisponível · load $(fmt_centesimos "$load1_pn")/núcleo"
  fi
  if [ "$DIAG_MEM_TOTAL_KIB" -gt 0 ]; then
    local mem_txt="disponível $(fmt_kib "$DIAG_MEM_DISP_KIB") de $(fmt_kib "$DIAG_MEM_TOTAL_KIB") ($(fmt_decimos "$DIAG_MEM_DISP_D")%)"
    if [ "$DIAG_SWAP_IN_DELTA" -gt 0 ] || [ "$DIAG_SWAP_OUT_DELTA" -gt 0 ]; then
      mem_txt="$mem_txt · swap com atividade agora"
    fi
    campo "Memória" "$mem_txt  [$(case "$nivel_mem" in 2) printf 'CRÍTICO';; 1) printf 'ATENÇÃO';; *) printf 'OK';; esac)]"
  else
    campo "Memória" "indisponível (/proc/meminfo ilegível)"
  fi
  if [ -n "$pior_montagem" ]; then
    local disco_txt="$(truncar_meio "$(sanitizar_caminho_exibicao "$pior_montagem")" 36) em ${pior_uso}% ($(fmt_kib "$pior_livre") livres)"
    if eh_inteiro "$pior_inode" && [ "$pior_inode" -ge "$LIM_INODE_ATENCAO" ]; then
      disco_txt="$disco_txt · inodes em ${pior_inode}%"
    fi
    campo "Disco" "$disco_txt  [$(case "$nivel_disco" in 2) printf 'CRÍTICO';; 1) printf 'ATENÇÃO';; *) printf 'OK';; esac)]"
  else
    campo "Disco" "indisponível (ver seção 9)"
  fi
  local app_principal
  app_principal=$(linha_aplicacao_principal)
  if [ -n "$app_principal" ]; then
    campo "Aplicação" "$(descricao_aplicacao "$app_principal")"
  elif [ "$IS_ROOT" -eq 0 ]; then
    campo "Aplicação" "nenhum Fluig/WildFly/Protheus identificado (sem root pode não aparecer)"
  else
    campo "Aplicação" "nenhum Fluig/WildFly/Java/Protheus identificado"
  fi
  if [ "${#AL_MSG[@]}" -eq 0 ]; then
    campo "Principal atenção" "nenhuma"
  else
    local principal_msg="" nivel_alvo
    for nivel_alvo in 2 1; do
      for i in "${!AL_MSG[@]}"; do
        if [ "${AL_NIVEL[$i]}" -eq "$nivel_alvo" ]; then principal_msg="${AL_MSG[$i]}"; break 2; fi
      done
    done
    campo "Principal atenção" "$principal_msg"
  fi

  # --- RESUMO: atenção separada de informação ---
  titulo_secao "RESUMO"
  printf '  Precisa de atenção:\n'
  if [ "${#AL_MSG[@]}" -eq 0 ]; then
    printf '    nenhum alerta nos limiares.\n'
  else
    limite=6; [ "$MODO" = "completo" ] && limite=12
    mostrados=0
    for nivel_alvo in 2 1; do
      for i in "${!AL_MSG[@]}"; do
        [ "${AL_NIVEL[$i]}" -eq "$nivel_alvo" ] || continue
        [ "$mostrados" -ge "$limite" ] && break 2
        local rotulo_txt
        case "${AL_NIVEL[$i]}" in 2) rotulo_txt="CRÍTICO" ;; *) rotulo_txt="ATENÇÃO" ;; esac
        if [ "$USAR_COR" -eq 1 ]; then
          local prefixo_alerta invisiveis
          prefixo_alerta="    • $(colorir "${AL_NIVEL[$i]}" "[$rotulo_txt]") "
          invisiveis=$(( ${#prefixo_alerta} - 6 - ${#rotulo_txt} - 3 ))
          imprimir_quebrado "$prefixo_alerta" "${AL_MSG[$i]}" "      " "$invisiveis"
        else
          imprimir_quebrado "    • [$rotulo_txt] " "${AL_MSG[$i]}" "      "
        fi
        mostrados=$(( mostrados + 1 ))
      done
    done
    if [ "${#AL_MSG[@]}" -gt "$mostrados" ]; then
      if [ "$MODO" = "completo" ]; then
        printf '    … e mais %d alerta(s) nas seções abaixo.\n' \
          $(( ${#AL_MSG[@]} - mostrados ))
      else
        printf '    … e mais %d alerta(s) — rode com --completo para ver todos.\n' \
          $(( ${#AL_MSG[@]} - mostrados ))
      fi
    fi
  fi
  printf '  Informações (sem alerta):\n'
  if [ "${#APPS_LINHAS[@]}" -eq 0 ]; then
    imprimir_quebrado "    • " "Nenhuma aplicação em destaque identificada (detalhe na seção 6)." "      "
  else
    mostrados=0
    for i in $(indices_apps_exibicao); do
      [ "$mostrados" -ge 4 ] && break
      imprimir_quebrado "    • " "$(descricao_aplicacao "${APPS_LINHAS[$i]}")" "      "
      mostrados=$(( mostrados + 1 ))
    done
    if [ "${#APPS_LINHAS[@]}" -gt "$mostrados" ]; then
      printf '    • … e mais %d aplicação(ões) na seção 6.\n' $(( ${#APPS_LINHAS[@]} - mostrados ))
    fi
  fi
  for linha in "${NOTAS[@]}"; do
    imprimir_quebrado "    • " "Nota: $linha" "      "
  done

  # --- 1) Servidor ---
  titulo_secao "1) SERVIDOR"
  campo "Sistema" "$DIAG_SO · kernel $DIAG_KERNEL · $DIAG_ARQ"
  campo "Virtualização" "$DIAG_VIRT"
  campo "Uptime" "$(fmt_duracao "$DIAG_UPTIME_SEG")$([ -n "$DIAG_BOOT_TEXTO" ] && printf ' (desde %s)' "$DIAG_BOOT_TEXTO")"
  if [ "$IS_ROOT" -eq 1 ]; then
    campo "Executado por" "$(usuario_exibicao "$DIAG_USUARIO")"
  else
    campo "Executado por" "$(usuario_exibicao "$DIAG_USUARIO") (sem root)"
  fi

  # --- 2) CPU ---
  titulo_secao "2) CPU E CARGA"
  campo "Núcleos" "$([ "$DIAG_NUCLEOS" -gt 0 ] && printf '%s' "$DIAG_NUCLEOS" || printf '?') lógicos · $(truncar "$DIAG_CPU_MODELO" $(( LARGURA - 40 )))"
  campo "Load 1/5/15" "$(fmt_centesimos "$DIAG_LOAD1_C") / $(fmt_centesimos "$DIAG_LOAD5_C") / $(fmt_centesimos "$DIAG_LOAD15_C")  ($(fmt_centesimos "$load1_pn") por núcleo)  $(rotulo_curto "$nivel_load")"
  if [ "$DIAG_CPU_USO_D" -ge 0 ]; then
    local barra_w=20; [ "$LARGURA" -lt 96 ] && barra_w=14
    campo "Uso agora" "$(barra "$DIAG_CPU_USO_D" "$nivel_cpu_uso" "$barra_w") $(fmt_decimos "$DIAG_CPU_USO_D")%  user $(fmt_decimos "$DIAG_CPU_USER_D")% · system $(fmt_decimos "$DIAG_CPU_SYS_D")% · idle $(fmt_decimos "$DIAG_CPU_IDLE_D")%"
    campo "Iowait / Steal" "iowait $(fmt_decimos "$DIAG_CPU_IOWAIT_D")% $(rotulo_curto "$nivel_iowait") · steal $(fmt_decimos "$DIAG_CPU_STEAL_D")% $(rotulo_curto "$nivel_steal")"
    if [ "$MODO" = "completo" ]; then
      imprimir_quebrado "  " "Janela de amostragem: $(fmt_decimos $(( JANELA_MS / 100 )))s (delta de duas leituras de /proc/stat). Steal = CPU roubada pelo hipervisor." "  "
    fi
  else
    campo "Uso agora" "— indisponível"
  fi
  # PSI só quando relevante ou no completo (é detalhe técnico)
  if [ "$DIAG_PSI_DISPONIVEL" -eq 1 ]; then
    if [ "$MODO" = "completo" ] || [ "$DIAG_PSI_MEM_SOME60_C" -gt 1000 ] \
       || [ "$DIAG_PSI_IO_SOME60_C" -gt 1000 ] || [ "$DIAG_PSI_CPU_SOME60_C" -gt 1000 ]; then
      campo "Pressão (PSI)" "CPU $(fmt_centesimos "$DIAG_PSI_CPU_SOME60_C")% · memória $(fmt_centesimos "$DIAG_PSI_MEM_SOME60_C")% (full $(fmt_centesimos "$DIAG_PSI_MEM_FULL60_C")%) · IO $(fmt_centesimos "$DIAG_PSI_IO_SOME60_C")% (full $(fmt_centesimos "$DIAG_PSI_IO_FULL60_C")%) — média de 60s"
    fi
  elif [ "$MODO" = "completo" ]; then
    campo "Pressão (PSI)" "— indisponível neste kernel"
  fi
  campo "Threads" "$DIAG_THREADS_RUNNING executando / $DIAG_THREADS_TOTAL no total · $DIAG_PROC_TOTAL processos (D $DIAG_PROC_D · zumbi $DIAG_PROC_Z)"

  # --- 3) Memória ---
  titulo_secao "3) MEMÓRIA E SWAP"
  if [ "$DIAG_MEM_TOTAL_KIB" -gt 0 ]; then
    local barra_w=20; [ "$LARGURA" -lt 96 ] && barra_w=14
    campo "RAM usada" "$(barra "$DIAG_MEM_USADA_D" "$nivel_mem" "$barra_w") $(fmt_decimos "$DIAG_MEM_USADA_D")% · $(fmt_kib "$DIAG_MEM_USADA_KIB") de $(fmt_kib "$DIAG_MEM_TOTAL_KIB")"
    campo "Disponível" "$(fmt_kib "$DIAG_MEM_DISP_KIB") ($(fmt_decimos "$DIAG_MEM_DISP_D")%)  $(rotulo_curto "$nivel_mem")"
    if [ "$MODO" = "completo" ]; then
      campo "Detalhe" "livre $(fmt_kib "${MEMINFO[MemFree]:--1}") · buffers $(fmt_kib "${MEMINFO[Buffers]:--1}") · cache $(fmt_kib "${MEMINFO[Cached]:--1}") · slab $(fmt_kib "${MEMINFO[Slab]:--1}") · shmem $(fmt_kib "${MEMINFO[Shmem]:--1}")"
      imprimir_quebrado "  " "Cache alto é normal no Linux; o que importa é o disponível (MemAvailable)." "  "
      if [ "$DIAG_CGROUP_LIMITE_KIB" -gt 0 ]; then
        campo "Limite cgroup" "limite $(fmt_kib "$DIAG_CGROUP_LIMITE_KIB") · atual $(fmt_kib "$DIAG_CGROUP_ATUAL_KIB")"
      fi
    elif [ "$DIAG_CGROUP_LIMITE_KIB" -gt 0 ]; then
      campo "Limite cgroup" "limite $(fmt_kib "$DIAG_CGROUP_LIMITE_KIB") · atual $(fmt_kib "$DIAG_CGROUP_ATUAL_KIB")"
    fi
  else
    printf '  — indisponível (/proc/meminfo ilegível)\n'
  fi
  if [ "$DIAG_SWAP_TOTAL_KIB" -eq 0 ]; then
    campo "Swap" "sem swap configurada  $(rotulo_curto 0)"
  elif [ "$DIAG_SWAP_TOTAL_KIB" -gt 0 ]; then
    local nivel_swap=0 atividade_txt="sem atividade"
    if [ "$DIAG_SWAP_USADA_D" -ge 600 ] && { [ "$DIAG_SWAP_IN_DELTA" -gt 0 ] || [ "$DIAG_SWAP_OUT_DELTA" -gt 0 ]; }; then
      nivel_swap=2
    elif [ "$DIAG_SWAP_USADA_D" -ge 250 ] || [ "$DIAG_SWAP_IN_DELTA" -gt 0 ] || [ "$DIAG_SWAP_OUT_DELTA" -gt 0 ]; then
      nivel_swap=1
    fi
    if [ "$DIAG_SWAP_IN_DELTA" -gt 0 ] || [ "$DIAG_SWAP_OUT_DELTA" -gt 0 ]; then
      atividade_txt="atividade: in ${DIAG_SWAP_IN_DELTA} / out ${DIAG_SWAP_OUT_DELTA} páginas"
    fi
    local barra_w=20; [ "$LARGURA" -lt 96 ] && barra_w=14
    local swap_txt="$(barra "$DIAG_SWAP_USADA_D" "$nivel_swap" "$barra_w") $(fmt_decimos "$DIAG_SWAP_USADA_D")% · $(fmt_kib "$DIAG_SWAP_USADA_KIB") de $(fmt_kib "$DIAG_SWAP_TOTAL_KIB")"
    # "sem atividade" só interessa no completo; atividade agora sempre aparece
    if [ "$MODO" = "completo" ] || [ "$DIAG_SWAP_IN_DELTA" -gt 0 ] || [ "$DIAG_SWAP_OUT_DELTA" -gt 0 ]; then
      swap_txt="$swap_txt · $atividade_txt"
    fi
    campo "Swap" "$swap_txt  $(rotulo_curto "$nivel_swap")"
  fi
  campo "Configuração" "swappiness ${DIAG_SWAPPINESS:-?} ($(interpretar_swappiness "$DIAG_SWAPPINESS")) · overcommit ${DIAG_OVERCOMMIT:-?} ($(interpretar_overcommit "$DIAG_OVERCOMMIT"))"
  if [ "$MODO" = "completo" ]; then
    campo "" "overcommit_ratio ${DIAG_OVERCOMMIT_RATIO:-?} · dirty_ratio ${DIAG_DIRTY_RATIO:-?} · dirty_background ${DIAG_DIRTY_BG_RATIO:-?}"
    if eh_inteiro "$DIAG_HUGE_TOTAL" && [ "$DIAG_HUGE_TOTAL" -gt 0 ]; then
      campo "" "hugepages: $DIAG_HUGE_TOTAL no total, $DIAG_HUGE_LIVRE livres"
    fi
  fi

  # --- 4) Disco ---
  titulo_secao "4) DISCO E INODE"
  if [ "${#DISCOS_LINHAS[@]}" -eq 0 ]; then
    printf '  — indisponível (ver seção 9)\n'
  else
    local barra_disco_w=0
    if [ "$LARGURA" -ge 110 ]; then barra_disco_w=16
    elif [ "$LARGURA" -ge 96 ]; then barra_disco_w=12; fi
    local mont_w=$(( LARGURA - 53 ))
    [ "$barra_disco_w" -gt 0 ] && mont_w=$(( mont_w - barra_disco_w - 3 ))
    [ "$mont_w" -lt 18 ] && mont_w=18
    [ "$mont_w" -gt 48 ] && mont_w=48
    # No rápido, no máximo 8 montagens (as de maior uso), sempre incluindo "/"
    local -a disco_idx=()
    limite=8; [ "$MODO" = "completo" ] && limite=999
    for i in "${!DISCOS_LINHAS[@]}"; do
      [ "${#disco_idx[@]}" -lt "$limite" ] && disco_idx+=("$i")
    done
    if [ "${#DISCOS_LINHAS[@]}" -gt "$limite" ]; then
      local tem_raiz=0
      for i in "${disco_idx[@]}"; do
        IFS="$(printf '\t')" read -r -a c <<< "${DISCOS_LINHAS[$i]}"
        [ "${c[0]}" = "/" ] && tem_raiz=1
      done
      if [ "$tem_raiz" -eq 0 ]; then
        for i in "${!DISCOS_LINHAS[@]}"; do
          IFS="$(printf '\t')" read -r -a c <<< "${DISCOS_LINHAS[$i]}"
          if [ "${c[0]}" = "/" ]; then disco_idx+=("$i"); break; fi
        done
      fi
    fi
    printf '  '; alinha_esq "MONTAGEM" "$mont_w"
    printf ' %-7s %9s %9s %5s ' "TIPO" "TAMANHO" "LIVRE" "USO"
    [ "$barra_disco_w" -gt 0 ] && printf '%*s ' $(( barra_disco_w + 2 )) ""
    printf '%6s %s\n' "INODE" "NÍVEL"
    for i in "${disco_idx[@]}"; do
      IFS="$(printf '\t')" read -r -a c <<< "${DISCOS_LINHAS[$i]}"
      local nivel_linha=0
      if eh_inteiro "${c[5]}" && [ "${c[5]}" -ge "$LIM_DISCO_CRITICO" ]; then nivel_linha=2
      elif eh_inteiro "${c[5]}" && [ "${c[5]}" -ge "$LIM_DISCO_ATENCAO" ]; then nivel_linha=1; fi
      if eh_inteiro "${c[6]}" && [ "${c[6]}" -ge "$LIM_INODE_CRITICO" ]; then nivel_linha=2
      elif eh_inteiro "${c[6]}" && [ "${c[6]}" -ge "$LIM_INODE_ATENCAO" ] && [ "$nivel_linha" -lt 1 ]; then nivel_linha=1; fi
      local uso_txt="-" inode_txt="-"
      eh_inteiro "${c[5]}" && [ "${c[5]}" -ge 0 ] && uso_txt="${c[5]}%"
      eh_inteiro "${c[6]}" && [ "${c[6]}" -ge 0 ] && inode_txt="${c[6]}%"
      local montagem_txt
      montagem_txt=$(truncar_meio "$(sanitizar_caminho_exibicao "${c[0]}")" "$mont_w")
      printf '  '; alinha_esq "$montagem_txt" "$mont_w"
      printf ' %-7s %9s %9s %5s ' "$(truncar "${c[1]}" 7)" \
        "$([ "${c[2]}" -ge 0 ] && fmt_kib "${c[2]}" || printf -- '-')" \
        "$([ "${c[4]}" -ge 0 ] && fmt_kib "${c[4]}" || printf -- '-')" "$uso_txt"
      if [ "$barra_disco_w" -gt 0 ]; then
        if eh_inteiro "${c[5]}" && [ "${c[5]}" -ge 0 ]; then
          printf '%s ' "$(barra $(( c[5] * 10 )) "$nivel_linha" "$barra_disco_w")"
        else
          printf '—%*s ' $(( barra_disco_w + 1 )) ""
        fi
      fi
      printf '%6s %s\n' "$inode_txt" "$(rotulo_curto "$nivel_linha")"
    done
    if [ "${#DISCOS_LINHAS[@]}" -gt "${#disco_idx[@]}" ]; then
      printf '  … e mais %d montagem(ns) — rode com --completo para ver todas.\n' \
        $(( ${#DISCOS_LINHAS[@]} - ${#disco_idx[@]} ))
    fi
  fi
  if [ "$MODO" = "completo" ]; then
    printf '  Maiores diretórios (profundidade 1; sem root pode subestimar):\n'
    if [ "${#MAIORES_DIRS_LINHAS[@]}" -eq 0 ]; then
      printf '    — nenhum acima de 100 MiB nos alvos varridos (ou varredura indisponível)\n'
    else
      local maior_dir=0 caminho_w=$(( LARGURA - 30 ))
      [ "$caminho_w" -lt 20 ] && caminho_w=20
      IFS="$(printf '\t')" read -r -a c <<< "${MAIORES_DIRS_LINHAS[0]}"
      maior_dir="${c[0]}"
      for linha in "${MAIORES_DIRS_LINHAS[@]}"; do
        IFS="$(printf '\t')" read -r -a c <<< "$linha"
        printf '    %10s  %s %s\n' "$(fmt_kib "${c[0]}")" \
          "$(barra "$(pct_decimos "${c[0]}" "$maior_dir")" 0 14)" \
          "$(truncar_meio "$(sanitizar_caminho_exibicao "${c[1]}")" "$caminho_w")"
      done
    fi
    if [ "$APAGADOS_QTD" -ge 0 ]; then
      campo "Apagados abertos" "$APAGADOS_QTD arquivo(s), $(fmt_kib "$APAGADOS_KIB") retidos"
    fi
  else
    imprimir_quebrado "  " "Sem varredura de diretórios no modo rápido (use --completo)." "  "
  fi

  # --- 5) Processos ---
  titulo_secao "5) PROCESSOS QUE MAIS CONSOMEM"
  local usuario_w=12 proc_w
  [ "$LARGURA" -ge 110 ] && usuario_w=18
  limite=5; [ "$MODO" = "completo" ] && limite=10
  printf '  CPU agora (100%% = 1 núcleo inteiro):\n'
  proc_w=$(( LARGURA - 44 - usuario_w ))
  [ "$proc_w" -lt 16 ] && proc_w=16
  [ "$proc_w" -gt 30 ] && proc_w=30
  printf '  %7s %7s ' "CPU%" "PID"; alinha_esq "PROCESSO" "$proc_w"
  printf ' '; alinha_esq "USUÁRIO" "$usuario_w"
  printf ' %10s %9s %s\n' "RSS" "TEMPO" "EST"
  mostrados=0
  for linha in "${TOP_CPU_LINHAS[@]}"; do
    [ "$mostrados" -ge "$limite" ] && break
    IFS="$(printf '\t')" read -r -a c <<< "$linha"
    local cpu_txt="-"
    [ "${c[0]}" -ge 0 ] && cpu_txt="$(fmt_decimos "${c[0]}")%"
    printf '  %7s %7s ' "$cpu_txt" "${c[1]}"
    alinha_esq "$(truncar "${c[2]}" "$proc_w")" "$proc_w"
    printf ' '; alinha_esq "$(truncar "${c[3]}" "$usuario_w")" "$usuario_w"
    printf ' %10s %9s %s\n' "$(fmt_kib "${c[4]}")" "$(fmt_duracao "${c[5]}")" "${c[6]}"
    mostrados=$(( mostrados + 1 ))
  done
  printf '  Memória (RSS):\n'
  proc_w=$(( LARGURA - 43 - usuario_w ))
  [ "$proc_w" -lt 16 ] && proc_w=16
  [ "$proc_w" -gt 30 ] && proc_w=30
  printf '  %10s %6s %7s ' "RSS" "%RAM" "PID"; alinha_esq "PROCESSO" "$proc_w"
  printf ' '; alinha_esq "USUÁRIO" "$usuario_w"
  printf ' %9s %s\n' "TEMPO" "EST"
  mostrados=0
  for linha in "${TOP_MEM_LINHAS[@]}"; do
    [ "$mostrados" -ge "$limite" ] && break
    IFS="$(printf '\t')" read -r -a c <<< "$linha"
    printf '  %10s %5s%% %7s ' "$(fmt_kib "${c[0]}")" "$(fmt_decimos "${c[7]}")" "${c[1]}"
    alinha_esq "$(truncar "${c[2]}" "$proc_w")" "$proc_w"
    printf ' '; alinha_esq "$(truncar "${c[3]}" "$usuario_w")" "$usuario_w"
    printf ' %9s %s\n' "$(fmt_duracao "${c[5]}")" "${c[6]}"
    mostrados=$(( mostrados + 1 ))
  done
  if [ "$MODO" = "completo" ]; then
    imprimir_quebrado "  " "Estado: R executando · S dormindo · D espera de IO · Z zumbi. CPU é delta real na janela, não a média de vida do ps. RSS inclui páginas compartilhadas." "  "
  fi

  # --- 6) Aplicações ---
  titulo_secao "6) APLICAÇÕES EM DESTAQUE"
  if [ "${#APPS_LINHAS[@]}" -eq 0 ]; then
    imprimir_quebrado "  " "Nenhuma aplicação identificada.$([ "$IS_ROOT" -eq 0 ] && printf ' Sem root e com hidepid, processo de outro usuário pode não aparecer — não conclua que caiu só por isso.')" "  "
  else
    for i in $(indices_apps_exibicao); do
      linha="${APPS_LINHAS[$i]}"
      IFS="$(printf '\t')" read -r -a c <<< "$linha"
      local pct_ram_app=-1
      [ "$DIAG_MEM_TOTAL_KIB" -gt 0 ] && pct_ram_app=$(pct_decimos "${c[6]}" "$DIAG_MEM_TOTAL_KIB")
      local portas_txt="porta(s): não visível(is)"
      [ "${c[15]}" != "-" ] && portas_txt="porta(s): ${c[15]}"
      imprimir_quebrado "  " "${c[1]} · PID ${c[2]} · $portas_txt · usuário ${c[3]} · no ar há $(fmt_duracao "${c[4]}") · estado ${c[8]}" "    "
      imprimir_quebrado "    " "RSS $(fmt_kib "${c[6]}") ($(fmt_decimos "$pct_ram_app")% da RAM) · CPU agora $([ "${c[5]}" -ge 0 ] && fmt_decimos "${c[5]}" || printf -- '-')% · threads ${c[7]}" "    "
      case "${c[0]}" in
        fluig|wildfly|jvm)
          if [ "${c[10]}" -gt 0 ]; then
            local xmx_pct_app
            xmx_pct_app=$(pct_decimos "${c[10]}" "$DIAG_MEM_TOTAL_KIB")
            local heap_txt="Heap: Xms $([ "${c[9]}" -gt 0 ] && fmt_kib "${c[9]}" || printf 'não definido') · Xmx $(fmt_kib "${c[10]}") ($(fmt_decimos "$xmx_pct_app")% da RAM)"
            [ "${c[11]}" -gt 0 ] && heap_txt="$heap_txt · MaxMetaspace $(fmt_kib "${c[11]}")"
            [ "${c[12]}" != "-" ] && heap_txt="$heap_txt · GC ${c[12]}"
            imprimir_quebrado "    " "$heap_txt" "    "
          else
            imprimir_quebrado "    " "Heap: Xms $([ "${c[9]}" -gt 0 ] && fmt_kib "${c[9]}" || printf 'não definido') · Xmx não definido (padrão da JVM)  [ATENÇÃO]" "    "
          fi
          if [ "$MODO" = "completo" ]; then
            imprimir_quebrado "    " "RSS acima do Xmx pode ser normal (metaspace, threads, buffers); compare com a pressão de memória." "    "
          fi
          ;;
      esac
      if [ "${c[13]}" -ge 0 ] || [ "${c[14]}" -ge 0 ]; then
        imprimir_quebrado "    " "Arquivos abertos: $([ "${c[13]}" -ge 0 ] && printf '%s' "${c[13]}" || printf 'sem permissão') / limite $([ "${c[14]}" -ge 0 ] && printf '%s' "${c[14]}" || printf '?')" "    "
      fi
      if [ "${c[16]}" != "-" ]; then
        imprimir_quebrado "    " "Diretório-base: $(truncar_meio "${c[16]}" $(( LARGURA - 22 )))" "    "
      fi
    done
    if [ "$MODO" = "completo" ]; then
      imprimir_quebrado "  " "Linha de comando completa nunca é exibida (pode conter segredo); só campos extraídos." "  "
    fi
  fi

  # --- 7) Configurações do Fluig (domain.xml) ---
  mostrar_secao_fluig_domain

  # --- 8) Rede ---
  titulo_secao "8) REDE (resumo)"
  if [ "${#REDE_LINHAS[@]}" -eq 0 ]; then
    printf '  — nenhuma interface além de loopback identificada\n'
  else
    # Rápido: só interfaces ativas (máx. 4), sem totais acumulados.
    local -a rede_idx=()
    if [ "$MODO" = "completo" ]; then
      for i in "${!REDE_LINHAS[@]}"; do rede_idx+=("$i"); done
    else
      for i in "${!REDE_LINHAS[@]}"; do
        IFS="$(printf '\t')" read -r -a c <<< "${REDE_LINHAS[$i]}"
        if [ "${c[1]}" = "up" ] && [ "${#rede_idx[@]}" -lt 4 ]; then rede_idx+=("$i"); fi
      done
      if [ "${#rede_idx[@]}" -eq 0 ]; then
        for i in "${!REDE_LINHAS[@]}"; do
          [ "${#rede_idx[@]}" -lt 4 ] && rede_idx+=("$i")
        done
      fi
    fi
    local iface_w=14
    if [ "$LARGURA" -ge 110 ]; then iface_w=22
    elif [ "$LARGURA" -ge 96 ]; then iface_w=16; fi
    local rede_com_totais=0
    [ "$MODO" = "completo" ] && [ "$LARGURA" -ge 110 ] && rede_com_totais=1
    printf '  '; alinha_esq "INTERFACE" "$iface_w"
    printf ' %-9s ' "ESTADO"; alinha_esq "IP" 15
    if [ "$rede_com_totais" -eq 1 ]; then
      printf ' %11s %11s %-22s %s\n' "RX total" "TX total" "TAXA aprox." "ERROS/DROPS"
    else
      printf ' %-22s %s\n' "TAXA aprox." "ERROS/DROPS"
    fi
    for i in "${rede_idx[@]}"; do
      IFS="$(printf '\t')" read -r -a c <<< "${REDE_LINHAS[$i]}"
      local taxa="-"
      if [ "${c[7]}" -ge 0 ]; then
        if [ "$USAR_UTF8" -eq 1 ]; then
          taxa="↓$(fmt_bytes "${c[7]}")/s ↑$(fmt_bytes "${c[8]}")/s"
        else
          taxa="rx $(fmt_bytes "${c[7]}")/s tx $(fmt_bytes "${c[8]}")/s"
        fi
      fi
      printf '  '; alinha_esq "$(truncar "${c[0]}" "$iface_w")" "$iface_w"
      printf ' %-9s ' "${c[1]}"; alinha_esq "$(truncar "${c[2]}" 15)" 15
      if [ "$rede_com_totais" -eq 1 ]; then
        printf ' %11s %11s %-22s %s/%s\n' "$(fmt_bytes "${c[3]}")" \
          "$(fmt_bytes "${c[4]}")" "$taxa" "${c[5]}" "${c[6]}"
      else
        printf ' %-22s %s/%s\n' "$taxa" "${c[5]}" "${c[6]}"
      fi
    done
    if [ "${#REDE_LINHAS[@]}" -gt "${#rede_idx[@]}" ]; then
      printf '  … e mais %d interface(s) — rode com --completo para ver todas.\n' \
        $(( ${#REDE_LINHAS[@]} - ${#rede_idx[@]} ))
    fi
  fi
  campo "TCP" "estab. $DIAG_TCP_ESTAB · TIME-WAIT $DIAG_TCP_TIMEWAIT · escutando $DIAG_TCP_LISTEN · gateway $([ "$DIAG_GATEWAY" -eq 1 ] && printf 'ok' || printf 'AUSENTE') · DNS $([ "$DIAG_NAMESERVERS" -ge 0 ] && printf '%s' "$DIAG_NAMESERVERS" || printf '?')"

  # --- 9) Serviços, OOM, usuários e limites ---
  titulo_secao "9) SERVIÇOS, OOM, USUÁRIOS E LIMITES"
  case "$DIAG_SERVICOS_STATUS" in
    nao_aplicavel) campo "Serviços falhos" "não aplicável (PID 1 não é systemd)" ;;
    indisponivel)  campo "Serviços falhos" "— indisponível" ;;
    *)
      if [ "${#SERVICOS_FALHOS_LINHAS[@]}" -eq 0 ]; then
        campo "Serviços falhos" "nenhum  $(rotulo_curto 0)"
      else
        campo "Serviços falhos" "${#SERVICOS_FALHOS_LINHAS[@]} unidade(s):"
        limite=5; [ "$MODO" = "completo" ] && limite=999
        mostrados=0
        for linha in "${SERVICOS_FALHOS_LINHAS[@]}"; do
          [ "$mostrados" -ge "$limite" ] && break
          IFS="$(printf '\t')" read -r -a c <<< "$linha"
          imprimir_quebrado "    • " "${c[0]} — ${c[1]:-}" "      "
          mostrados=$(( mostrados + 1 ))
        done
        if [ "${#SERVICOS_FALHOS_LINHAS[@]}" -gt "$mostrados" ]; then
          printf '    … e mais %d unidade(s) — rode com --completo.\n' \
            $(( ${#SERVICOS_FALHOS_LINHAS[@]} - mostrados ))
        fi
      fi
      ;;
  esac
  if [ "$DIAG_OOM_24H" -ge 0 ] || [ "$DIAG_OOM_7D" -ge 0 ]; then
    campo "OOM killer" "últimas 24h: $([ "$DIAG_OOM_24H" -ge 0 ] && printf '%s evento(s)' "$DIAG_OOM_24H" || printf 'não consultado') · até 7 dias: $([ "$DIAG_OOM_7D" -ge 0 ] && printf '%s evento(s)' "$DIAG_OOM_7D" || printf '— (--completo)')$([ -n "$DIAG_OOM_ULTIMO" ] && printf ' · mais recente: %s' "$DIAG_OOM_ULTIMO")"
  else
    campo "OOM killer" "— indisponível (sem permissão; não significa \"sem OOM\")"
  fi
  campo "Usuários logados" "$([ "$DIAG_SESSOES" -ge 0 ] && printf '%s' "$DIAG_SESSOES" || printf '?') sessão(ões)$([ -n "$DIAG_USUARIOS_LOGADOS" ] && printf ' · %s' "$DIAG_USUARIOS_LOGADOS")"
  campo "Limites da sessão" "arquivos (ulimit -n) ${DIAG_ULIMIT_N:-?} · processos (ulimit -u) ${DIAG_ULIMIT_U:-?}"
  if [ "$MODO" = "completo" ]; then
    imprimir_quebrado "  " "Limites acima são da sua sessão; o limite do serviço pode ser outro (ver arquivos abertos na seção 6)." "  "
  fi
  if [ -n "$DIAG_NTP" ]; then
    campo "Relógio (NTP)" "sincronizado: $([ "$DIAG_NTP" = "yes" ] && printf 'sim' || printf 'não')"
  fi
  if [ "${#IND_COLETA[@]}" -gt 0 ]; then
    if [ "$MODO" = "completo" ]; then
      printf '  Coletas indisponíveis:\n'
      for i in "${!IND_COLETA[@]}"; do
        imprimir_quebrado "    • " "${IND_COLETA[$i]} — ${IND_MOTIVO[$i]}" "      "
      done
    else
      local nomes_ind=""
      for i in "${!IND_COLETA[@]}"; do
        nomes_ind="${nomes_ind:+$nomes_ind, }${IND_COLETA[$i]}"
      done
      campo "Indisponível" "$nomes_ind (motivos no --completo)"
    fi
  fi

  # --- 10) Próximos passos ---
  titulo_secao "10) PRÓXIMOS PASSOS (somente leitura)"
  limite=3; [ "$MODO" = "completo" ] && limite=4
  mostrados=0
  while IFS= read -r linha; do
    [ -n "$linha" ] || continue
    [ "$mostrados" -ge "$limite" ] && break
    imprimir_quebrado "  • " "$linha" "    "
    mostrados=$(( mostrados + 1 ))
  done <<EOF
$(proximos_passos)
EOF
  linha_separadora
  imprimir_quebrado " " "Coleta concluída em $(fmt_decimos "$DURACAO_TENTHS")s · modo $modo_txt · nada foi alterado neste servidor." " "
}


# --- Apresentação: JSON ------------------------------------------------------------
mostrar_json() {
  local linha i primeiro
  local -a c=()
  printf '{\n'
  printf '  "script": "diag-servidor.sh",\n'
  printf '  "versao": %s,\n' "$(json_str "$VERSAO")"
  printf '  "coletado_em": %s,\n' "$(json_str "$DIAG_DATA_ISO")"
  printf '  "modo": %s,\n' "$(json_str "$MODO")"
  printf '  "somente_leitura": true,\n'
  printf '  "host": {"hostname": %s, "so": %s, "kernel": %s, "arquitetura": %s, "uptime_seg": %s, "virtualizacao": %s, "container": %s, "root": %s, "usuario": %s},\n' \
    "$(json_str "$DIAG_HOSTNAME")" "$(json_str "$DIAG_SO")" \
    "$(json_str "$DIAG_KERNEL")" "$(json_str "$DIAG_ARQ")" \
    "$(json_inteiro_ou_null "$DIAG_UPTIME_SEG")" "$(json_str "$DIAG_VIRT")" \
    "$([ "$DIAG_CONTAINER" -eq 1 ] && printf 'true' || printf 'false')" \
    "$([ "$IS_ROOT" -eq 1 ] && printf 'true' || printf 'false')" \
    "$(json_str "$(usuario_exibicao "$DIAG_USUARIO")")"
  printf '  "semaforo_geral": %s,\n' "$(json_str "$(nome_nivel "$PIOR_NIVEL")")"

  printf '  "alertas": ['
  primeiro=1
  for i in "${!AL_MSG[@]}"; do
    [ "$primeiro" -eq 1 ] || printf ','
    primeiro=0
    printf '\n    {"nivel": %s, "metrica": %s, "valor": %s, "limiar": %s, "mensagem": %s}' \
      "$(json_str "$(nome_nivel "${AL_NIVEL[$i]}")")" \
      "$(json_str "${AL_METRICA[$i]}")" \
      "$(json_num "${AL_VALOR[$i]}")" \
      "$(json_num "${AL_LIMIAR[$i]}")" \
      "$(json_str "${AL_MSG[$i]}")"
  done
  [ "$primeiro" -eq 1 ] || printf '\n  '
  printf '],\n'

  printf '  "cpu": {"nucleos": %s, "modelo": %s, "load1": %s, "load5": %s, "load15": %s, "load1_por_nucleo": %s, "uso_pct": %s, "user_pct": %s, "system_pct": %s, "idle_pct": %s, "iowait_pct": %s, "steal_pct": %s, "janela_amostragem_seg": %s, "psi_cpu_some_avg60_pct": %s, "psi_memoria_some_avg60_pct": %s, "psi_memoria_full_avg60_pct": %s, "psi_io_some_avg60_pct": %s, "psi_io_full_avg60_pct": %s},\n' \
    "$(json_inteiro_ou_null "$DIAG_NUCLEOS")" "$(json_str "$DIAG_CPU_MODELO")" \
    "$(json_centesimos "$DIAG_LOAD1_C")" "$(json_centesimos "$DIAG_LOAD5_C")" \
    "$(json_centesimos "$DIAG_LOAD15_C")" \
    "$(json_centesimos "$(load_por_nucleo_c "$DIAG_LOAD1_C")")" \
    "$(json_decimos "$DIAG_CPU_USO_D")" "$(json_decimos "$DIAG_CPU_USER_D")" \
    "$(json_decimos "$DIAG_CPU_SYS_D")" "$(json_decimos "$DIAG_CPU_IDLE_D")" \
    "$(json_decimos "$DIAG_CPU_IOWAIT_D")" "$(json_decimos "$DIAG_CPU_STEAL_D")" \
    "$(json_decimos $(( JANELA_MS / 100 )))" \
    "$(json_centesimos "$DIAG_PSI_CPU_SOME60_C")" \
    "$(json_centesimos "$DIAG_PSI_MEM_SOME60_C")" \
    "$(json_centesimos "$DIAG_PSI_MEM_FULL60_C")" \
    "$(json_centesimos "$DIAG_PSI_IO_SOME60_C")" \
    "$(json_centesimos "$DIAG_PSI_IO_FULL60_C")"

  printf '  "memoria": {"total_kib": %s, "disponivel_kib": %s, "usada_kib": %s, "usada_pct": %s, "disponivel_pct": %s, "livre_kib": %s, "buffers_kib": %s, "cache_kib": %s, "swap_total_kib": %s, "swap_usada_kib": %s, "swap_usada_pct": %s, "swap_in_delta_paginas": %s, "swap_out_delta_paginas": %s, "swappiness": %s, "overcommit_memory": %s, "overcommit_ratio": %s, "dirty_ratio": %s, "dirty_background_ratio": %s, "cgroup_limite_kib": %s, "cgroup_atual_kib": %s},\n' \
    "$(json_inteiro_ou_null "$DIAG_MEM_TOTAL_KIB")" \
    "$(json_inteiro_ou_null "$DIAG_MEM_DISP_KIB")" \
    "$(json_inteiro_ou_null "$DIAG_MEM_USADA_KIB")" \
    "$(json_decimos "$DIAG_MEM_USADA_D")" "$(json_decimos "$DIAG_MEM_DISP_D")" \
    "$(json_inteiro_ou_null "${MEMINFO[MemFree]:--1}")" \
    "$(json_inteiro_ou_null "${MEMINFO[Buffers]:--1}")" \
    "$(json_inteiro_ou_null "${MEMINFO[Cached]:--1}")" \
    "$(json_inteiro_ou_null "$DIAG_SWAP_TOTAL_KIB")" \
    "$(json_inteiro_ou_null "$DIAG_SWAP_USADA_KIB")" \
    "$(json_decimos "$DIAG_SWAP_USADA_D")" \
    "$(json_inteiro_ou_null "$DIAG_SWAP_IN_DELTA")" \
    "$(json_inteiro_ou_null "$DIAG_SWAP_OUT_DELTA")" \
    "$(json_inteiro_ou_null "$DIAG_SWAPPINESS")" \
    "$(json_inteiro_ou_null "$DIAG_OVERCOMMIT")" \
    "$(json_inteiro_ou_null "$DIAG_OVERCOMMIT_RATIO")" \
    "$(json_inteiro_ou_null "$DIAG_DIRTY_RATIO")" \
    "$(json_inteiro_ou_null "$DIAG_DIRTY_BG_RATIO")" \
    "$(json_inteiro_ou_null "$DIAG_CGROUP_LIMITE_KIB")" \
    "$(json_inteiro_ou_null "$DIAG_CGROUP_ATUAL_KIB")"

  printf '  "discos": ['
  primeiro=1
  for linha in "${DISCOS_LINHAS[@]}"; do
    IFS="$(printf '\t')" read -r -a c <<< "$linha"
    [ "$primeiro" -eq 1 ] || printf ','
    primeiro=0
    printf '\n    {"montagem": %s, "tipo": %s, "total_kib": %s, "usado_kib": %s, "disponivel_kib": %s, "uso_pct": %s, "inode_uso_pct": %s, "rede": %s}' \
      "$(json_str "$(sanitizar_caminho_exibicao "${c[0]}")")" "$(json_str "${c[1]}")" \
      "$(json_inteiro_ou_null "${c[2]}")" "$(json_inteiro_ou_null "${c[3]}")" \
      "$(json_inteiro_ou_null "${c[4]}")" "$(json_inteiro_ou_null "${c[5]}")" \
      "$(json_inteiro_ou_null "${c[6]}")" \
      "$([ "${c[7]}" = "1" ] && printf 'true' || printf 'false')"
  done
  [ "$primeiro" -eq 1 ] || printf '\n  '
  printf '],\n'

  printf '  "maiores_diretorios": ['
  primeiro=1
  for linha in "${MAIORES_DIRS_LINHAS[@]}"; do
    IFS="$(printf '\t')" read -r -a c <<< "$linha"
    local caminho_json
    caminho_json=$(sanitizar_caminho_exibicao "${c[1]}")
    [ "$primeiro" -eq 1 ] || printf ','
    primeiro=0
    printf '\n    {"tamanho_kib": %s, "caminho": %s}' \
      "$(json_inteiro_ou_null "${c[0]}")" "$(json_str "$caminho_json")"
  done
  [ "$primeiro" -eq 1 ] || printf '\n  '
  printf '],\n'
  printf '  "apagados_abertos": {"quantidade": %s, "retido_kib": %s},\n' \
    "$(json_inteiro_ou_null "$APAGADOS_QTD")" "$(json_inteiro_ou_null "$APAGADOS_KIB")"

  printf '  "processos_top_cpu_agora": ['
  primeiro=1
  for linha in "${TOP_CPU_LINHAS[@]}"; do
    IFS="$(printf '\t')" read -r -a c <<< "$linha"
    [ "$primeiro" -eq 1 ] || printf ','
    primeiro=0
    printf '\n    {"pid": %s, "comando": %s, "usuario": %s, "cpu_pct_agora_1_nucleo": %s, "rss_kib": %s, "tempo_vida_seg": %s, "estado": %s}' \
      "$(json_inteiro_ou_null "${c[1]}")" "$(json_str "${c[2]}")" \
      "$(json_str "${c[3]}")" "$(json_decimos "${c[0]}")" \
      "$(json_inteiro_ou_null "${c[4]}")" "$(json_inteiro_ou_null "${c[5]}")" \
      "$(json_str "${c[6]}")"
  done
  [ "$primeiro" -eq 1 ] || printf '\n  '
  printf '],\n'

  printf '  "processos_top_memoria": ['
  primeiro=1
  for linha in "${TOP_MEM_LINHAS[@]}"; do
    IFS="$(printf '\t')" read -r -a c <<< "$linha"
    [ "$primeiro" -eq 1 ] || printf ','
    primeiro=0
    printf '\n    {"pid": %s, "comando": %s, "usuario": %s, "rss_kib": %s, "rss_pct_ram": %s, "cpu_pct_agora_1_nucleo": %s, "tempo_vida_seg": %s, "estado": %s}' \
      "$(json_inteiro_ou_null "${c[1]}")" "$(json_str "${c[2]}")" \
      "$(json_str "${c[3]}")" "$(json_inteiro_ou_null "${c[0]}")" \
      "$(json_decimos "${c[7]}")" "$(json_decimos "${c[4]}")" \
      "$(json_inteiro_ou_null "${c[5]}")" "$(json_str "${c[6]}")"
  done
  [ "$primeiro" -eq 1 ] || printf '\n  '
  printf '],\n'
  printf '  "processos_resumo": {"total": %s, "estado_d": %s, "zumbis": %s},\n' \
    "$DIAG_PROC_TOTAL" "$DIAG_PROC_D" "$DIAG_PROC_Z"

  printf '  "aplicacoes": ['
  primeiro=1
  for linha in "${APPS_LINHAS[@]}"; do
    IFS="$(printf '\t')" read -r -a c <<< "$linha"
    local pct_ram_app=-1 portas_json="null"
    [ "$DIAG_MEM_TOTAL_KIB" -gt 0 ] && pct_ram_app=$(pct_decimos "${c[6]}" "$DIAG_MEM_TOTAL_KIB")
    [ "${c[15]}" != "-" ] && portas_json="[${c[15]}]"
    [ "$primeiro" -eq 1 ] || printf ','
    primeiro=0
    # Cmdline completa NUNCA entra no JSON; só campos extraídos e seguros
    printf '\n    {"tipo": %s, "rotulo": %s, "pid": %s, "usuario": %s, "tempo_vida_seg": %s, "cpu_pct_agora_1_nucleo": %s, "rss_kib": %s, "rss_pct_ram": %s, "threads": %s, "estado": %s, "xms_kib": %s, "xmx_kib": %s, "max_metaspace_kib": %s, "gc": %s, "fds_abertos": %s, "limite_arquivos_abertos": %s, "portas_escutando": %s}' \
      "$(json_str "${c[0]}")" "$(json_str "${c[1]}")" \
      "$(json_inteiro_ou_null "${c[2]}")" "$(json_str "${c[3]}")" \
      "$(json_inteiro_ou_null "${c[4]}")" "$(json_decimos "${c[5]}")" \
      "$(json_inteiro_ou_null "${c[6]}")" "$(json_decimos "$pct_ram_app")" \
      "$(json_inteiro_ou_null "${c[7]}")" "$(json_str "${c[8]}")" \
      "$(json_inteiro_ou_null "${c[9]}")" "$(json_inteiro_ou_null "${c[10]}")" \
      "$(json_inteiro_ou_null "${c[11]}")" \
      "$([ "${c[12]}" = "-" ] && printf 'null' || json_str "${c[12]}")" \
      "$(json_inteiro_ou_null "${c[13]}")" "$(json_inteiro_ou_null "${c[14]}")" \
      "$portas_json"
  done
  [ "$primeiro" -eq 1 ] || printf '\n  '
  printf '],\n'

  # Configurações do Fluig: só lista branca validada; segredo nunca entra.
  local caminho_fluig_json="null"
  if [ -n "$DIAG_FLUIG_CAMINHO" ]; then
    if [ "$ANONIMO" -eq 1 ] && [ "$DIAG_FLUIG_CAMINHO" != "/app/fluig/appserver/domain/configuration/domain.xml" ]; then
      caminho_fluig_json="null"
    else
      caminho_fluig_json=$(json_str "$(sanitizar_caminho_exibicao "$DIAG_FLUIG_CAMINHO")")
    fi
  fi
  printf '  "fluig_domain_xml": {"status": %s, "motivo": %s, "caminho": %s, "origem_caminho": %s, "ressalva": %s,\n' \
    "$(json_str "$DIAG_FLUIG_STATUS")" "$(json_str_ou_null "$DIAG_FLUIG_MOTIVO")" \
    "$caminho_fluig_json" "$(json_str_ou_null "$DIAG_FLUIG_ORIGEM")" \
    "$(json_str_ou_null "$DIAG_FLUIG_RESSALVA")"
  printf '    "datasources_total": %s, "datasources": [' \
    "$(json_inteiro_config_ou_null "$DIAG_FLUIG_DS_TOTAL")"
  primeiro=1
  for linha in "${FLUIG_DS_LINHAS[@]}"; do
    IFS="$(printf '\t')" read -r -a c <<< "$linha"
    [ "$primeiro" -eq 1 ] || printf ','
    primeiro=0
    printf '\n      {"tipo": %s, "perfil": %s, "nome_exibido": %s, "nome_omitido": %s, "jndi_exibido": %s, "jndi_omitido": %s, "driver_tipo": %s, "habilitado": %s, "jta": %s, "isolamento_transacao": %s, "pool": {"minimo": %s, "maximo": %s, "inicial": %s, "prefill": %s, "use_strict_min": %s, "flush_strategy": %s}, "timeouts": {"bloqueio_ms": %s, "ocioso_min": %s, "consulta_seg": %s, "tentativas": %s, "espera_entre_tentativas_ms": %s, "xa_seg": %s}, "validacao": {"segundo_plano": %s, "segundo_plano_ms": %s, "ao_entregar": %s, "falha_rapida": %s}, "statements": {"cache_preparadas": %s, "compartilhar": %s, "rastrear": %s}}' \
      "$(json_str "${c[1]}")" "$(json_str_ou_null "${c[2]}")" \
      "$(json_str_ou_null "${c[3]}")" "$(json_bool_ou_null "${c[4]}")" \
      "$(json_str_ou_null "${c[5]}")" "$(json_bool_ou_null "${c[6]}")" \
      "$(json_str_ou_null "${c[7]}")" "$(json_bool_ou_null "${c[8]}")" \
      "$(json_bool_ou_null "${c[9]}")" "$(json_str_ou_null "${c[29]}")" \
      "$(json_inteiro_config_ou_null "${c[10]}")" \
      "$(json_inteiro_config_ou_null "${c[11]}")" \
      "$(json_inteiro_config_ou_null "${c[12]}")" \
      "$(json_bool_ou_null "${c[13]}")" "$(json_bool_ou_null "${c[14]}")" \
      "$(json_str_ou_null "${c[15]}")" \
      "$(json_inteiro_config_ou_null "${c[16]}")" \
      "$(json_inteiro_config_ou_null "${c[17]}")" \
      "$(json_inteiro_config_ou_null "${c[18]}")" \
      "$(json_inteiro_config_ou_null "${c[19]}")" \
      "$(json_inteiro_config_ou_null "${c[20]}")" \
      "$(json_inteiro_config_ou_null "${c[21]}")" \
      "$(json_bool_ou_null "${c[22]}")" \
      "$(json_inteiro_config_ou_null "${c[23]}")" \
      "$(json_bool_ou_null "${c[24]}")" "$(json_bool_ou_null "${c[25]}")" \
      "$(json_inteiro_config_ou_null "${c[26]}")" \
      "$(json_bool_ou_null "${c[27]}")" "$(json_str_ou_null "${c[28]}")"
  done
  [ "$primeiro" -eq 1 ] || printf '\n    '
  printf '],\n'
  printf '    "transacoes": {"timeout_padrao_seg": %s, "estatisticas_habilitadas": %s},\n' \
    "$(json_inteiro_ou_null "$DIAG_FLUIG_TX_TIMEOUT_SEG")" \
    "$(json_bool_ou_null "$DIAG_FLUIG_TX_ESTATISTICAS")"
  printf '    "servidor_web": {"listeners_total": %s, "listeners": [' \
    "$(json_inteiro_config_ou_null "$DIAG_FLUIG_LISTENER_TOTAL")"
  primeiro=1
  for linha in "${FLUIG_LISTENER_LINHAS[@]}"; do
    IFS="$(printf '\t')" read -r -a c <<< "$linha"
    [ "$primeiro" -eq 1 ] || printf ','
    primeiro=0
    printf '\n      {"protocolo": %s, "nome_exibido": %s, "socket_binding": %s, "max_post_bytes": %s, "max_header_bytes": %s, "max_headers": %s, "max_parametros": %s, "max_cookies": %s, "max_conexoes": %s, "worker": %s, "buffer_pool": %s}' \
      "$(json_str "${c[1]}")" "$(json_str_ou_null "${c[2]}")" \
      "$(json_str_ou_null "${c[3]}")" \
      "$(json_inteiro_config_ou_null "${c[4]}")" \
      "$(json_inteiro_config_ou_null "${c[5]}")" \
      "$(json_inteiro_config_ou_null "${c[6]}")" \
      "$(json_inteiro_config_ou_null "${c[7]}")" \
      "$(json_inteiro_config_ou_null "${c[8]}")" \
      "$(json_inteiro_config_ou_null "${c[9]}")" \
      "$(json_str_ou_null "${c[10]}")" "$(json_str_ou_null "${c[11]}")"
  done
  [ "$primeiro" -eq 1 ] || printf '\n    '
  printf '], "servlet_containers": ['
  primeiro=1
  for linha in "${FLUIG_SERVLET_LINHAS[@]}"; do
    IFS="$(printf '\t')" read -r -a c <<< "$linha"
    [ "$primeiro" -eq 1 ] || printf ','
    primeiro=0
    printf '\n      {"nome_exibido": %s, "sessao_timeout_min": %s, "max_sessoes": %s}' \
      "$(json_str_ou_null "${c[1]}")" \
      "$(json_inteiro_config_ou_null "${c[2]}")" \
      "$(json_inteiro_config_ou_null "${c[3]}")"
  done
  [ "$primeiro" -eq 1 ] || printf '\n    '
  printf '], "buffer_caches": ['
  primeiro=1
  for linha in "${FLUIG_BCACHE_LINHAS[@]}"; do
    IFS="$(printf '\t')" read -r -a c <<< "$linha"
    [ "$primeiro" -eq 1 ] || printf ','
    primeiro=0
    printf '\n      {"nome_exibido": %s, "buffer_size_bytes": %s, "buffers_por_regiao": %s, "max_regioes": %s}' \
      "$(json_str_ou_null "${c[1]}")" \
      "$(json_inteiro_config_ou_null "${c[2]}")" \
      "$(json_inteiro_config_ou_null "${c[3]}")" \
      "$(json_inteiro_config_ou_null "${c[4]}")"
  done
  [ "$primeiro" -eq 1 ] || printf '\n    '
  printf '], "portas_configuradas": ['
  primeiro=1
  local vistas_json=" "
  for linha in "${FLUIG_SOCKET_LINHAS[@]}"; do
    IFS="$(printf '\t')" read -r -a c <<< "$linha"
    [ "${c[2]}" != "-" ] || continue
    case "$vistas_json" in *" ${c[1]}=${c[2]} "*) continue ;; esac
    vistas_json="$vistas_json${c[1]}=${c[2]} "
    [ "$primeiro" -eq 1 ] || printf ','
    primeiro=0
    printf '\n      {"nome": %s, "porta": %s}' \
      "$(json_str "${c[1]}")" "$(json_inteiro_config_ou_null "${c[2]}")"
  done
  [ "$primeiro" -eq 1 ] || printf '\n    '
  printf ']},\n'
  printf '    "threads": {"pools_total": %s, "pools": [' \
    "$(json_inteiro_config_ou_null "$DIAG_FLUIG_THREADS_TOTAL")"
  primeiro=1
  for linha in "${FLUIG_THREAD_LINHAS[@]}"; do
    IFS="$(printf '\t')" read -r -a c <<< "$linha"
    [ "$primeiro" -eq 1 ] || printf ','
    primeiro=0
    printf '\n      {"origem": %s, "nome_exibido": %s, "io_threads": %s, "core_threads": %s, "max_threads": %s, "fila": %s, "keepalive_ms": %s, "stack_bytes": %s}' \
      "$(json_str "${c[1]}")" "$(json_str_ou_null "${c[2]}")" \
      "$(json_inteiro_config_ou_null "${c[3]}")" \
      "$(json_inteiro_config_ou_null "${c[4]}")" \
      "$(json_inteiro_config_ou_null "${c[5]}")" \
      "$(json_inteiro_config_ou_null "${c[6]}")" \
      "$(json_inteiro_config_ou_null "${c[7]}")" \
      "$(json_inteiro_config_ou_null "${c[8]}")"
  done
  [ "$primeiro" -eq 1 ] || printf '\n    '
  printf '], "buffer_pools": ['
  primeiro=1
  for linha in "${FLUIG_BPOOL_LINHAS[@]}"; do
    IFS="$(printf '\t')" read -r -a c <<< "$linha"
    [ "$primeiro" -eq 1 ] || printf ','
    primeiro=0
    printf '\n      {"nome_exibido": %s, "buffer_size_bytes": %s, "buffers_por_fatia": %s, "max_memoria_bytes": %s, "memoria_direta": %s}' \
      "$(json_str_ou_null "${c[1]}")" \
      "$(json_inteiro_config_ou_null "${c[2]}")" \
      "$(json_inteiro_config_ou_null "${c[3]}")" \
      "$(json_inteiro_config_ou_null "${c[4]}")" \
      "$(json_bool_ou_null "${c[5]}")"
  done
  [ "$primeiro" -eq 1 ] || printf '\n    '
  printf ']},\n'
  printf '    "memoria_jvm": {"grupos_total": %s, "grupos_servidor": [' \
    "$(json_inteiro_config_ou_null "$DIAG_FLUIG_JVM_TOTAL")"
  primeiro=1
  for linha in "${FLUIG_JVM_LINHAS[@]}"; do
    IFS="$(printf '\t')" read -r -a c <<< "$linha"
    [ "$primeiro" -eq 1 ] || printf ','
    primeiro=0
    printf '\n      {"grupo_exibido": %s, "jvm_exibida": %s, "heap_inicial_kib": %s, "heap_maximo_kib": %s, "permgen_inicial_kib": %s, "permgen_maximo_kib": %s, "xms_kib": %s, "xmx_kib": %s, "metaspace_inicial_kib": %s, "max_metaspace_kib": %s, "xss_kib": %s, "max_direct_kib": %s, "gc": %s, "max_pausa_gc_ms": %s, "initiating_heap_occupancy_percent": %s}' \
      "$(json_str_ou_null "${c[1]}")" "$(json_str_ou_null "${c[2]}")" \
      "$(json_inteiro_config_ou_null "${c[3]}")" \
      "$(json_inteiro_config_ou_null "${c[4]}")" \
      "$(json_inteiro_config_ou_null "${c[5]}")" \
      "$(json_inteiro_config_ou_null "${c[6]}")" \
      "$(json_inteiro_config_ou_null "${c[7]}")" \
      "$(json_inteiro_config_ou_null "${c[8]}")" \
      "$(json_inteiro_config_ou_null "${c[9]}")" \
      "$(json_inteiro_config_ou_null "${c[10]}")" \
      "$(json_inteiro_config_ou_null "${c[11]}")" \
      "$(json_inteiro_config_ou_null "${c[12]}")" \
      "$(json_str_ou_null "${c[13]}")" \
      "$(json_inteiro_config_ou_null "${c[14]}")" \
      "$(json_inteiro_config_ou_null "${c[15]}")"
  done
  [ "$primeiro" -eq 1 ] || printf '\n    '
  printf ']}},\n'

  printf '  "rede": {"interfaces": ['
  primeiro=1
  for linha in "${REDE_LINHAS[@]}"; do
    IFS="$(printf '\t')" read -r -a c <<< "$linha"
    [ "$primeiro" -eq 1 ] || printf ','
    primeiro=0
    printf '\n    {"interface": %s, "estado": %s, "ip": %s, "rx_bytes": %s, "tx_bytes": %s, "erros": %s, "drops": %s, "rx_bytes_por_seg_aprox": %s, "tx_bytes_por_seg_aprox": %s}' \
      "$(json_str "${c[0]}")" "$(json_str "${c[1]}")" \
      "$([ "${c[2]}" = "-" ] && printf 'null' || json_str "${c[2]}")" \
      "$(json_inteiro_ou_null "${c[3]}")" "$(json_inteiro_ou_null "${c[4]}")" \
      "$(json_inteiro_ou_null "${c[5]}")" "$(json_inteiro_ou_null "${c[6]}")" \
      "$(json_inteiro_ou_null "${c[7]}")" "$(json_inteiro_ou_null "${c[8]}")"
  done
  [ "$primeiro" -eq 1 ] || printf '\n  '
  printf '], "tcp_estabelecidas": %s, "tcp_time_wait": %s, "tcp_escutando": %s, "gateway_presente": %s, "nameservers": %s},\n' \
    "$(json_inteiro_ou_null "$DIAG_TCP_ESTAB")" \
    "$(json_inteiro_ou_null "$DIAG_TCP_TIMEWAIT")" \
    "$(json_inteiro_ou_null "$DIAG_TCP_LISTEN")" \
    "$([ "$DIAG_GATEWAY" -eq 1 ] && printf 'true' || printf 'false')" \
    "$(json_inteiro_ou_null "$DIAG_NAMESERVERS")"

  printf '  "servicos_falhos": ['
  primeiro=1
  for linha in "${SERVICOS_FALHOS_LINHAS[@]}"; do
    IFS="$(printf '\t')" read -r -a c <<< "$linha"
    [ "$primeiro" -eq 1 ] || printf ','
    primeiro=0
    printf '\n    {"unidade": %s, "descricao": %s}' \
      "$(json_str "${c[0]}")" "$(json_str "${c[1]:-}")"
  done
  [ "$primeiro" -eq 1 ] || printf '\n  '
  printf '],\n'
  printf '  "oom": {"eventos_24h": %s, "eventos_7d": %s, "ultimo_em": %s},\n' \
    "$(json_inteiro_ou_null "$DIAG_OOM_24H")" \
    "$(json_inteiro_ou_null "$DIAG_OOM_7D")" \
    "$([ -n "$DIAG_OOM_ULTIMO" ] && json_str "$DIAG_OOM_ULTIMO" || printf 'null')"
  printf '  "sessoes_logadas": %s,\n' "$(json_inteiro_ou_null "$DIAG_SESSOES")"
  printf '  "ntp_sincronizado": %s,\n' \
    "$([ "$DIAG_NTP" = "yes" ] && printf 'true' || { [ "$DIAG_NTP" = "no" ] && printf 'false' || printf 'null'; })"

  printf '  "indisponiveis": ['
  primeiro=1
  for i in "${!IND_COLETA[@]}"; do
    [ "$primeiro" -eq 1 ] || printf ','
    primeiro=0
    printf '\n    {"coleta": %s, "motivo": %s}' \
      "$(json_str "${IND_COLETA[$i]}")" "$(json_str "${IND_MOTIVO[$i]}")"
  done
  [ "$primeiro" -eq 1 ] || printf '\n  '
  printf '],\n'
  printf '  "duracao_seg": %s\n' "$(json_decimos "$DURACAO_TENTHS")"
  printf '}\n'
}

# --- Ajuda / versão ---------------------------------------------------------------
mostrar_ajuda() {
  cat <<'EOF'
diag-servidor.sh — Diagnóstico do Servidor (somente leitura)

Uso: diag-servidor.sh [opções]

  --rapido      Foto rápida (padrão): sem varredura de diretórios. ~5s
  --completo    Inclui maiores diretórios, apagados-abertos e OOM de 7 dias. ~30s
  --sem-cor     Desliga cores e emojis (útil para colar em chamado)
  --anonimo     Oculta hostname, IPs e usuários (para compartilhar a saída)
  --json        Saída em JSON (implica --sem-cor; sem texto decorativo)
  --ajuda, -h   Mostra esta ajuda e sai
  --versao      Mostra a versão e sai

Exemplos:
  ./diag-servidor.sh
  ./diag-servidor.sh --completo
  ./diag-servidor.sh --json > diagnostico.json   (o redirecionamento é seu;
                                                  o script em si não grava nada)
  sudo ./diag-servidor.sh --completo             (sudo é opcional: sem root
                                                  funciona, com avisos)

Segurança: somente leitura. Não mata processo, não reinicia serviço, não
altera configuração, não grava arquivo e não envia nada pela rede.
Linha de comando completa de processo nunca é exibida (pode conter segredo).
As configurações do Fluig são lidas do domain.xml por lista branca:
pool do banco, timeout de transação, threads/limites web e heap.
Senha, usuário, URL de conexão e trecho bruto do XML nunca são exibidos.

Códigos de saída: 0 = OK · 1 = ATENÇÃO · 2 = CRÍTICO ·
                  64 = erro de uso · 70 = erro interno · 130 = interrompido
(1 e 2 não significam que o script falhou; refletem o semáforo.)

Ambiente: NO_COLOR desliga cores. COLUMNS força a largura de exibição
(80 a 120 colunas). DIAG_TIMEOUT_TOTAL (segundos) ajusta o teto global
das coletas opcionais mais lentas. DIAG_FLUIG_DOMAIN_XML=/caminho/domain.xml
aponta outro domain.xml (instalação fora do padrão ou teste); sem ela, o
script procura no caminho padrão e em equivalentes conhecidos, sem
varrer o disco.
EOF
}

# --- Main ---------------------------------------------------------------------------
main() {
  local arg
  for arg in "$@"; do
    case "$arg" in
      --rapido|--completo)
        local novo_modo="${arg#--}"
        if [ "$MODO_DEFINIDO" -eq 1 ] && [ "$MODO" != "$novo_modo" ]; then
          printf 'Erro: --rapido e --completo são conflitantes; escolha um.\n' >&2
          mostrar_ajuda >&2
          exit 64
        fi
        MODO="$novo_modo"; MODO_DEFINIDO=1
        ;;
      --sem-cor) SEM_COR=1 ;;
      --anonimo) ANONIMO=1 ;;
      --json) SAIDA_JSON=1; SEM_COR=1 ;;
      --ajuda|-h) mostrar_ajuda; exit 0 ;;
      --versao) printf 'diag-servidor.sh %s\n' "$VERSAO"; exit 0 ;;
      *)
        printf 'Erro: opção desconhecida: %s\n' "$arg" >&2
        mostrar_ajuda >&2
        exit 64
        ;;
    esac
  done
  [ "$MODO" = "completo" ] && JANELA_SEG=2

  if [ ! -d /proc ] || [ ! -r /proc/stat ]; then
    printf 'Erro: /proc não disponível. Este script é para Linux.\n' >&2
    exit 70
  fi

  trap 'printf "\nInterrompido pelo usuário — nada foi alterado neste servidor.\n" >&2; exit 130' INT

  # Locale de coleta estável (parse não depende do idioma da VM).
  # UTF-8 é detectado antes, para barras/separadores bonitos quando possível.
  local locale_atual="${LC_ALL:-${LANG:-}}"
  case "$(minusculas "$locale_atual")" in
    *utf-8*|*utf8*) USAR_UTF8=1 ;;
  esac
  if locale -a 2>/dev/null | grep -qiE '^C\.utf-?8$'; then
    export LC_ALL=C.UTF-8
  else
    export LC_ALL=C
  fi

  [ "$(id -u 2>/dev/null)" = "0" ] && IS_ROOT=1
  if [ -t 1 ] && [ "$SEM_COR" -eq 0 ] && [ -z "${NO_COLOR:-}" ] && [ "${TERM:-}" != "dumb" ]; then
    USAR_COR=1
  fi
  CLK_TCK=$(getconf CLK_TCK 2>/dev/null); eh_inteiro "$CLK_TCK" || CLK_TCK=100
  PAGE_SIZE=$(getconf PAGESIZE 2>/dev/null); eh_inteiro "$PAGE_SIZE" || PAGE_SIZE=4096

  INICIO_MS=$(agora_ms)
  local prazo_total_ms=0
  if [ -n "${DIAG_TIMEOUT_TOTAL:-}" ]; then
    local timeout_total="$DIAG_TIMEOUT_TOTAL"
    case "$timeout_total" in *[!0-9]*|???????*) timeout_total="" ;; esac
    if [ -n "$timeout_total" ] && [ "$((10#$timeout_total))" -gt 0 ]; then
      prazo_total_ms=$(( INICIO_MS + 10#$timeout_total * 1000 ))
    else
      printf 'Aviso: DIAG_TIMEOUT_TOTAL inválido (%s); ignorando.\n' "$DIAG_TIMEOUT_TOTAL" >&2
    fi
  fi

  # Janela única de amostragem: A -> coletas leves -> B (delta = "agora")
  amostrar_a
  coletar_identidade
  coletar_cpu_info
  coletar_memoria
  coletar_disco
  aguardar_janela
  amostrar_b_e_calcular_cpu
  coletar_processos_e_aplicacoes
  nomear_aplicacoes
  coletar_rede
  coletar_servicos
  coletar_oom
  coletar_usuarios_limites
  coletar_fluig_domain_xml
  if [ "$prazo_total_ms" -eq 0 ] || [ "$(agora_ms)" -lt "$prazo_total_ms" ]; then
    coletar_maiores_diretorios
    coletar_apagados_abertos
  elif [ "$MODO" = "completo" ]; then
    registrar_indisponivel "maiores_diretorios" "teto DIAG_TIMEOUT_TOTAL atingido antes da varredura"
  fi

  avaliar_tudo
  DURACAO_TENTHS=$(( ($(agora_ms) - INICIO_MS) / 100 ))

  if [ "$SAIDA_JSON" -eq 1 ]; then
    mostrar_json
  else
    detectar_largura
    mostrar_terminal
  fi
  exit "$PIOR_NIVEL"
}

main "$@"
