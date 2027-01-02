#!/usr/bin/env bash
# VaultOps — baixar: curl -fLO https://carlloscabrall.github.io/vault-ops/scripts/baixar-automacoes.sh && bash baixar-automacoes.sh
#   depois: bash automacoesagro/replica-volume-bucket.sh
# Réplica via bucket nas duas direções (pergunta e ordem do Carlos):
#   Você está baixando para o bucket ou está enviando?
#   1) Baixando para o bucket   (= origem -> bucket)
#   2) Enviando                 (= bucket -> destino)
# Depois da direção, o cadastro nesta ordem: bucket -> senha (invisível) ->
# endpoint + confirmação. Só depois do cadastro vêm as pastas:
# Quer a apps? / Confirme o caminho [/volume/apps]:, wcmdir e wdk-data.
# Pastas: apps, wcmdir e/ou wdk-data. No bucket a estrutura é sempre
# apps/ wcmdir/ wdk-data/ (mesmo se o caminho local confirmado for outro).
# A senha fica só na memória desta execução, nunca gravada no servidor.
# Uso: bash replica-volume-bucket.sh

# Endpoint: NUNCA gravado aqui. No cadastro (bucket -> senha -> endpoint), o
# script pergunta "Qual a URL do endpoint?" em toda execução e pede
# confirmação ("Endpoint: <endpoint> — confirma? (s/N)"), porque a URL pode
# mudar. Não confirmar pede de novo; vazio/inválido para sem transferir nada.

# --- Ajuda e validação de argumentos (antes de qualquer pergunta ou envio) ---
case "${1:-}" in
  --ajuda|--help|-h)
    cat <<'AJUDA'
Réplica via bucket — apps, wcmdir e/ou wdk-data entre o /volume e o bucket.

Uso:
  bash replica-volume-bucket.sh  (pergunta direção, bucket, senha, endpoint e pastas;
                                   dry-run primeiro e confirmação antes de transferir)
  bash replica-volume-bucket.sh --ajuda

Segurança: bucket, senha e endpoint são perguntados em toda execução.
A senha fica só na memória desta execução (nunca gravada em arquivo,
nunca vai para o log). Endpoint é confirmado antes de usar. Dry-run
primeiro e confirmação antes de qualquer transferência. Nada é
apagado no destino.
Baixar (comando único, cria a pasta automacoesagro com tudo):
  curl -fLO https://carlloscabrall.github.io/vault-ops/scripts/baixar-automacoes.sh && bash baixar-automacoes.sh
  bash automacoesagro/replica-volume-bucket.sh
AJUDA
    exit 0
    ;;
  '') ;;
  *)
    echo "ERRO: opção desconhecida: $1" >&2
    echo "Use: bash replica-volume-bucket.sh --ajuda" >&2
    exit 2
    ;;
esac
if [ "$#" -gt 1 ]; then
  echo "ERRO: passe no máximo uma opção. Use: bash replica-volume-bucket.sh --ajuda" >&2
  exit 2
fi
# aws CLI precisa existir (o script não instala nada sozinho).
if ! command -v aws >/dev/null 2>&1; then
  echo "ERRO: aws CLI não encontrado neste servidor." >&2
  echo "Instale/configure o aws CLI (ou rode num servidor que já tenha) e tente de novo. Nada foi transferido." >&2
  exit 1
fi
ENDPOINT=""

# Access key: deixe vazio para usar o nome do bucket (é o que ele digita no aws configure).
# Se o Jenkins entregar uma access key diferente do nome do bucket, preencha aqui uma vez.
ACCESS_KEY=""

set -o pipefail

# Limpa a credencial da memória ao sair, cancelar ou interromper (Ctrl+C).
limpar_credencial() {
  unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY SENHA ACCESS_KEY_EFETIVA
}
# Credencial velha herdada do servidor não se mistura com a digitada.
unset AWS_PROFILE AWS_SESSION_TOKEN AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY
trap limpar_credencial EXIT
trap 'echo; echo "Interrompido. Nada além do que já tinha sido transferido foi concluído."; exit 130' INT TERM

erro() { echo "ERRO: $*" >&2; }

# --- aws CLI precisa existir (não instala nada sozinho) ---
if ! command -v aws >/dev/null 2>&1; then
  erro "aws CLI não encontrado neste servidor."
  echo "Instale/configure o aws CLI (ou rode num servidor que já tenha) e tente de novo. Nada foi transferido." >&2
  exit 1
fi

# Remove espaços das pontas e barra(s) do fim (menos se for só "/").
limpar_caminho() {
  local caminho="$1"
  caminho="${caminho#"${caminho%%[![:space:]]*}"}"
  caminho="${caminho%"${caminho##*[![:space:]]}"}"
  case "$caminho" in
    "~") caminho="$HOME" ;;
    "~/"*) caminho="$HOME/${caminho#~/}" ;;
  esac
  while [ "${#caminho}" -gt 1 ] && [ "${caminho%/}" != "$caminho" ]; do
    caminho="${caminho%/}"
  done
  printf '%s' "$caminho"
}

# Transforma caminho relativo em absoluto (sem exigir que exista ainda).
caminho_absoluto() {
  local caminho="$1"
  case "$caminho" in
    /*) ;;
    *) caminho="$PWD/$caminho" ;;
  esac
  # Resolve ./ e ../ sem seguir link simbólico, quando o realpath existe.
  if command -v realpath >/dev/null 2>&1; then
    realpath -sm -- "$caminho"
  else
    printf '%s' "$caminho"
  fi
}

# Pergunta sim/não. Padrão é Não (ENTER = não).
perguntar_sim_nao() {
  local pergunta="$1" resposta
  printf '%s (s/N) ' "$pergunta"
  read -r resposta || resposta=""
  case "$resposta" in
    s|S|sim|SIM|Sim|y|Y|yes|YES) return 0 ;;
    *) return 1 ;;
  esac
}

# Endpoint: perguntado em TODA execução (a URL pode mudar), com confirmação,
# como última parte do cadastro (bucket -> senha -> endpoint).
# Não confirmar pede de novo; vazio/inválido para sem transferir nada.
# A URL nunca fica gravada no script nem no log: só vale nesta execução.
perguntar_endpoint() {
  local digitado confirma resto host
  while true; do
    printf 'Qual a URL do endpoint? '
    if ! read -r digitado; then
      erro "endpoint vazio. Nada foi transferido."
      return 1
    fi
    ENDPOINT="$(limpar_caminho "$digitado")"
    if [ -z "$ENDPOINT" ]; then
      erro "endpoint vazio. Nada foi transferido."
      return 1
    fi
    resto=""
    case "$ENDPOINT" in
      http://*) resto="${ENDPOINT#http://}" ;;
      https://*) resto="${ENDPOINT#https://}" ;;
    esac
    host="${resto%%/*}"
    case "$ENDPOINT" in
      *[[:space:]]*|*'<'*|*'>'*|*'?'*|*'#'*) host="" ;;
    esac
    case "$host" in
      ''|*@*)
        erro "endpoint inválido: '$ENDPOINT' (precisa ser uma URL http:// ou https://, sem espaço e sem senha na URL). Nada foi transferido."
        return 1
        ;;
    esac
    printf 'Endpoint: %s — confirma? (s/N) ' "$ENDPOINT"
    read -r confirma || confirma=""
    case "$confirma" in
      s|S|sim|SIM|Sim|y|Y|yes|YES) return 0 ;;
      *)
        echo "Endpoint não confirmado. Vamos de novo: confira a URL (ela pode ter mudado)."
        ENDPOINT=""
        ;;
    esac
  done
}

tamanho_bytes() {
  local bytes
  bytes="$(du -sb -- "$1" 2>/dev/null | cut -f1)"
  case "$bytes" in
    ''|*[!0-9]*) printf '0' ;;
    *) printf '%s' "$bytes" ;;
  esac
}

tamanho_legivel() {
  awk -v b="$1" 'BEGIN {
    split("B KB MB GB TB", u, " "); i = 1
    while (b >= 1024 && i < 5) { b /= 1024; i++ }
    if (i == 1) printf "%d %s", b, u[i]; else printf "%.1f %s", b, u[i]
  }'
}

# aws s3 sempre com o endpoint perguntado e confirmado nesta execução.
# A credencial vai só no ambiente deste processo do aws (nunca exportada
# para du, tee, date etc.).
aws_s3() {
  AWS_ACCESS_KEY_ID="$ACCESS_KEY_EFETIVA" AWS_SECRET_ACCESS_KEY="$SENHA" \
    aws s3 "$@" --endpoint-url "$ENDPOINT"
}

# Tamanho no bucket (só para o resumo do "enviando"; "quando der").
# Se a consulta falhar, devolve erro e o resumo mostra "não calculado" —
# quem decide se pode seguir é o dry-run, logo depois.
tamanho_bucket() {
  local total
  total="$(aws_s3 ls "s3://$BUCKET/$1/" --recursive --summarize 2>/dev/null \
    | awk -F':[[:space:]]*' '/^Total Size:/ { v = $2 } END { if (v != "") print v }')" || return 1
  case "$total" in
    ''|*[!0-9]*) return 1 ;;
  esac
  printf '%s' "$total"
}

# A pasta de destino ("enviando") já tem conteúdo?
# Retorna 0 = tem conteúdo (ou não deu para verificar), 1 = vazia.
destino_tem_conteudo() {
  local achado
  achado="$(find "$1" -mindepth 1 -maxdepth 1 -print -quit 2>/dev/null)" || return 0
  [ -n "$achado" ]
}

echo "=== Réplica via bucket ==="
echo

# --- 1: direção (primeira pergunta, nas palavras do Carlos) ---
# 1) Baixando para o bucket = origem -> bucket
# 2) Enviando               = bucket -> destino
DIRECAO=""
while [ -z "$DIRECAO" ]; do
  echo "Você está baixando para o bucket ou está enviando?"
  echo "  1) Baixando para o bucket"
  echo "  2) Enviando"
  printf 'Digite 1 ou 2 (ou baixar/enviar): '
  if ! read -r resposta_direcao; then
    erro "nenhuma direção escolhida. Nada foi transferido."
    exit 1
  fi
  resposta_direcao="$(limpar_caminho "$resposta_direcao")"
  case "$resposta_direcao" in
    1|baixar|Baixar|BAIXAR|baixando|Baixando|BAIXANDO|\
    "baixar para o bucket"|"Baixar para o bucket"|\
    "baixando para o bucket"|"Baixando para o bucket")
      DIRECAO="baixando-para-bucket"
      ;;
    2|enviar|Enviar|ENVIAR|enviando|Enviando|ENVIANDO)
      DIRECAO="enviando"
      ;;
    *)
      echo "Opção inválida: '$resposta_direcao'. Digite 1 (baixando para o bucket) ou 2 (enviando)."
      echo
      ;;
  esac
done

if [ "$DIRECAO" = "baixando-para-bucket" ]; then
  VERBO_GERUNDIO="Baixando"
  VERBO_PASSADO="baixadas para o bucket"
  echo "Direção: baixando para o bucket"
else
  VERBO_GERUNDIO="Enviando"
  VERBO_PASSADO="enviadas"
  echo "Direção: enviando"
  echo "Atenção: arquivos que já existirem no destino com o mesmo nome"
  echo "serão atualizados/sobrescritos pelo sync. Nada é apagado no destino."
fi
echo

# --- 2: cadastro — bucket ---
printf 'Qual o bucket? '
read -r BUCKET_DIGITADO || BUCKET_DIGITADO=""
BUCKET="$(limpar_caminho "$BUCKET_DIGITADO")"
BUCKET="${BUCKET#s3://}"
while [ "${BUCKET%/}" != "$BUCKET" ]; do BUCKET="${BUCKET%/}"; done
if [ -z "$BUCKET" ]; then
  erro "bucket vazio. Nada foi transferido."
  exit 1
fi
# Se digitarem bucket/pasta, a primeira parte é o bucket e o resto vira prefixo
# (o prefixo pode ter espaço; o nome do bucket, não). A estrutura
# apps/ wcmdir/ wdk-data/ fica dentro desse prefixo.
NOME_BUCKET="${BUCKET%%/*}"
if [ -z "$NOME_BUCKET" ]; then
  erro "bucket inválido: '$BUCKET' (faltou o nome do bucket). Nada foi transferido."
  exit 1
fi
case "$NOME_BUCKET" in
  *[[:space:]]*)
    erro "bucket com espaço não é válido: '$NOME_BUCKET'. Nada foi transferido."
    exit 1
    ;;
esac

# --- 3: cadastro — senha (invisível; só na memória desta execução) ---
printf 'Qual a senha do bucket? '
IFS= read -r -s SENHA || SENHA=""
echo
case "$SENHA" in
  *[![:space:]]*) ;;
  *)
    erro "senha vazia. Nada foi transferido."
    exit 1
    ;;
esac

# --- 4: cadastro — endpoint (perguntado e confirmado em toda execução) ---
perguntar_endpoint || exit 1

# Equivalente ao aws configure, mas só nesta execução: nada é gravado em ~/.aws
# nem em arquivo. Bucket = access key (ou ACCESS_KEY do topo), senha = secret
# key; os dois vão só no ambiente do processo do aws (ver aws_s3 acima).
ACCESS_KEY_EFETIVA="${ACCESS_KEY:-$NOME_BUCKET}"
export AWS_PAGER=""
# Endpoint compatível costuma assinar com us-east-1 quando nenhuma região foi definida.
export AWS_DEFAULT_REGION="${AWS_DEFAULT_REGION:-us-east-1}"

# --- 5: só depois do cadastro — quais pastas, confirmando o caminho ---
# Baixando para o bucket o caminho é a origem; enviando, o destino.
# ENTER aceita o padrão.
NOMES=()
CAMINHOS=()

for item in "apps:/volume/apps" "wcmdir:/volume/wcmdir" "wdk-data:/volume/wdk-data"; do
  nome="${item%%:*}"
  padrao="${item#*:}"
  if perguntar_sim_nao "Quer a $nome?"; then
    printf 'Confirme o caminho [%s]: ' "$padrao"
    read -r digitado || digitado=""
    caminho="$(limpar_caminho "$digitado")"
    [ -n "$caminho" ] || caminho="$padrao"
    caminho="$(caminho_absoluto "$caminho")"
    if [ "$caminho" = "/" ]; then
      erro "não dá para usar a raiz (/) como pasta da $nome."
      echo "Confira o caminho e rode de novo. Nada foi transferido." >&2
      exit 1
    fi
    if [ "$DIRECAO" = "baixando-para-bucket" ]; then
      if [ ! -d "$caminho" ]; then
        erro "a pasta de origem da $nome não existe ou não é uma pasta: $caminho"
        echo "Confira o caminho e rode de novo. Nada foi transferido." >&2
        exit 1
      fi
    else
      if [ -e "$caminho" ] && [ ! -d "$caminho" ]; then
        erro "o destino da $nome já existe e não é uma pasta: $caminho"
        echo "Confira o caminho e rode de novo. Nada foi transferido." >&2
        exit 1
      fi
      # Destino repetido misturaria duas pastas do bucket no mesmo lugar.
      for ja_escolhido in "${CAMINHOS[@]}"; do
        if [ "$ja_escolhido" = "$caminho" ]; then
          erro "o destino $caminho já foi escolhido para outra pasta."
          echo "Cada pasta precisa de um destino próprio. Nada foi transferido." >&2
          exit 1
        fi
      done
      if [ ! -e "$caminho" ]; then
        echo "  (o destino $caminho ainda não existe: ele só será criado depois da confirmação final)"
      elif destino_tem_conteudo "$caminho"; then
        echo "  (atenção: $caminho já tem conteúdo — arquivos com o mesmo nome serão sobrescritos)"
      fi
    fi
    NOMES+=("$nome")
    CAMINHOS+=("$caminho")
  fi
done

if [ "${#NOMES[@]}" -eq 0 ]; then
  echo "Nenhuma pasta escolhida (apps, wcmdir, wdk-data). Nada foi transferido."
  exit 1
fi

# Origem e destino de cada pasta, já na direção escolhida.
ORIGENS=()
DESTINOS=()
for i in "${!NOMES[@]}"; do
  if [ "$DIRECAO" = "baixando-para-bucket" ]; then
    ORIGENS+=("${CAMINHOS[$i]}")
    DESTINOS+=("s3://$BUCKET/${NOMES[$i]}/")
  else
    ORIGENS+=("s3://$BUCKET/${NOMES[$i]}/")
    DESTINOS+=("${CAMINHOS[$i]}")
  fi
done

# --- Resumo (com a seta da direção e o tamanho, quando der) ---
echo
if [ "$DIRECAO" = "baixando-para-bucket" ]; then
  echo "Resumo (baixando para o bucket):"
else
  echo "Resumo (enviando):"
fi
TOTAL_BYTES=0
TOTAL_CONHECIDO=1
TAMANHOS=()
for i in "${!NOMES[@]}"; do
  if [ "$DIRECAO" = "baixando-para-bucket" ]; then
    bytes="$(tamanho_bytes "${CAMINHOS[$i]}")"
    TAMANHOS+=("$bytes")
    TOTAL_BYTES=$((TOTAL_BYTES + bytes))
    printf '  %-8s %s  (%s)  →  %s\n' \
      "${NOMES[$i]}" "${ORIGENS[$i]}" "$(tamanho_legivel "$bytes")" "${DESTINOS[$i]}"
  else
    if bytes="$(tamanho_bucket "${NOMES[$i]}")"; then
      TAMANHOS+=("$bytes")
      TOTAL_BYTES=$((TOTAL_BYTES + bytes))
      tamanho_txt="a enviar: $(tamanho_legivel "$bytes")"
      if [ "$bytes" -eq 0 ]; then
        tamanho_txt="$tamanho_txt — atenção: vazio ou inexistente no bucket"
      fi
    else
      TAMANHOS+=("-1")
      TOTAL_CONHECIDO=0
      tamanho_txt="tamanho no bucket não calculado"
    fi
    if [ -d "${CAMINHOS[$i]}" ]; then
      destino_txt="destino atual: $(tamanho_legivel "$(tamanho_bytes "${CAMINHOS[$i]}")")"
    else
      destino_txt="destino ainda não existe (será criado após a confirmação final)"
    fi
    printf '  %-8s %s  →  %s  (%s; %s)\n' \
      "${NOMES[$i]}" "${ORIGENS[$i]}" "${DESTINOS[$i]}" "$tamanho_txt" "$destino_txt"
  fi
done
if [ "$TOTAL_CONHECIDO" -eq 1 ]; then
  echo "  Total: $(tamanho_legivel "$TOTAL_BYTES")"
else
  echo "  Total: não calculado por completo (veja o dry-run abaixo)"
fi
echo "  Endpoint: $ENDPOINT"
if [ "$DIRECAO" = "baixando-para-bucket" ]; then
  echo "  Nada é apagado no bucket: o sync só adiciona/atualiza, sem apagar nada."
else
  echo "  Arquivos existentes no destino com o mesmo nome serão"
  echo "  atualizados/sobrescritos. Nada é apagado no destino: o sync só"
  echo "  adiciona/atualiza, sem apagar nada."
fi
echo

# Log datado (sem senha e sem a URL do endpoint). Se a pasta atual estiver
# dentro de uma das pastas locais envolvidas, o log vai para /tmp para não
# entrar na transferência nem ser sobrescrito por ela.
LOG="replica-volume-bucket-$(date +%Y%m%d-%H%M%S).log"
for i in "${!CAMINHOS[@]}"; do
  case "$PWD/" in
    "${CAMINHOS[$i]}"/*) LOG="${TMPDIR:-/tmp}/$LOG" ;;
  esac
done
if ! ( : >>"$LOG" ) 2>/dev/null; then
  LOG="${TMPDIR:-/tmp}/replica-volume-bucket-$(date +%Y%m%d-%H%M%S).log"
fi
{
  echo "== Réplica via bucket | direção: $DIRECAO | $(date '+%d/%m/%Y %H:%M:%S') =="
  for i in "${!NOMES[@]}"; do
    if [ "${TAMANHOS[$i]}" -ge 0 ]; then
      echo "${NOMES[$i]}: ${ORIGENS[$i]} → ${DESTINOS[$i]} ($(tamanho_legivel "${TAMANHOS[$i]}"))"
    else
      echo "${NOMES[$i]}: ${ORIGENS[$i]} → ${DESTINOS[$i]} (tamanho não calculado)"
    fi
  done
  if [ "$TOTAL_CONHECIDO" -eq 1 ]; then
    echo "Total: $(tamanho_legivel "$TOTAL_BYTES")"
  fi
  echo "Endpoint confirmado nesta execução (não gravado no log)."
} >>"$LOG"

# --- Dry-run primeiro: mostra o que seria transferido, sem transferir nada ---
echo "Dry-run (simulação, nada é transferido ainda):"
for i in "${!NOMES[@]}"; do
  echo "--- ${NOMES[$i]}: ${ORIGENS[$i]} → ${DESTINOS[$i]}"
  echo "--- dry-run ${NOMES[$i]} ---" >>"$LOG"
  aws_s3 sync "${ORIGENS[$i]}" "${DESTINOS[$i]}" --dryrun 2>&1 | tee -a "$LOG"
  status="${PIPESTATUS[0]}"
  if [ "$status" -ne 0 ]; then
    erro "o dry-run falhou na pasta ${NOMES[$i]} (bucket, senha, endpoint ou rede?)."
    echo "Nada foi transferido. Confira o log: $LOG" >&2
    echo "FALHA no dry-run da pasta ${NOMES[$i]} em $(date '+%d/%m/%Y %H:%M:%S')" >>"$LOG"
    exit 1
  fi
done
echo

# --- Enviando para destino que já tem conteúdo: confirmação reforçada ---
# (reconfere agora, depois do dry-run, o estado real de cada destino)
if [ "$DIRECAO" = "enviando" ]; then
  COM_CONTEUDO=()
  for i in "${!NOMES[@]}"; do
    if [ -d "${CAMINHOS[$i]}" ] && destino_tem_conteudo "${CAMINHOS[$i]}"; then
      COM_CONTEUDO+=("${NOMES[$i]} (${CAMINHOS[$i]})")
    fi
  done
  if [ "${#COM_CONTEUDO[@]}" -gt 0 ]; then
    echo "Confirmação reforçada: estes destinos já têm conteúdo e arquivos com o"
    echo "mesmo nome serão atualizados/sobrescritos:"
    for item in "${COM_CONTEUDO[@]}"; do
      echo "  - $item"
    done
    printf 'Para continuar mesmo assim, digite BAIXAR: '
    read -r reforco || reforco=""
    case "$(limpar_caminho "$reforco")" in
      BAIXAR|Baixar|baixar) ;;
      *)
        echo "Cancelado na confirmação reforçada. Nada foi enviado (foi só o dry-run). Log: $LOG"
        echo "Cancelado na confirmação reforçada em $(date '+%d/%m/%Y %H:%M:%S')" >>"$LOG"
        exit 0
        ;;
    esac
    echo
  fi
fi

# --- 1 confirmação final ---
INEXISTENTES=()
if [ "$DIRECAO" = "enviando" ]; then
  for i in "${!NOMES[@]}"; do
    [ -e "${CAMINHOS[$i]}" ] || INEXISTENTES+=("${CAMINHOS[$i]}")
  done
fi
if [ "$DIRECAO" = "baixando-para-bucket" ]; then
  PERGUNTA_FINAL="Baixar para o bucket agora?"
elif [ "${#INEXISTENTES[@]}" -gt 0 ]; then
  PERGUNTA_FINAL="Enviar agora? (o(s) destino(s) que ainda não existe(m) será(ão) criado(s) agora)"
else
  PERGUNTA_FINAL="Enviar agora?"
fi
if ! perguntar_sim_nao "$PERGUNTA_FINAL"; then
  echo "Cancelado. Nada foi transferido (foi só o dry-run) e nenhuma pasta foi criada. Log: $LOG"
  echo "Cancelado na confirmação final em $(date '+%d/%m/%Y %H:%M:%S')" >>"$LOG"
  exit 0
fi

# --- Destino inexistente só é criado agora, depois da confirmação final ---
if [ "${#INEXISTENTES[@]}" -gt 0 ]; then
  CRIADAS=()
  for destino in "${INEXISTENTES[@]}"; do
    if ! mkdir -p -- "$destino"; then
      erro "não consegui criar a pasta de destino: $destino"
      if [ "${#CRIADAS[@]}" -gt 0 ]; then
        echo "Pastas vazias já criadas: ${CRIADAS[*]}" >&2
      fi
      echo "Nada foi enviado ainda. Confira permissão/caminho e rode de novo. Log: $LOG" >&2
      echo "FALHA ao criar destino $destino em $(date '+%d/%m/%Y %H:%M:%S')" >>"$LOG"
      exit 1
    fi
    CRIADAS+=("$destino")
    echo "Pasta de destino criada: $destino"
    echo "Destino criado: $destino" >>"$LOG"
  done
fi

# --- Transferência, uma pasta por vez, com progresso ---
# O sync nunca apaga nada no destino: só adiciona/atualiza.
INICIO="$(date +%s)"
CONCLUIDAS=()
for i in "${!NOMES[@]}"; do
  echo
  echo "$VERBO_GERUNDIO ${NOMES[$i]}: ${ORIGENS[$i]} → ${DESTINOS[$i]} ..."
  echo "--- $VERBO_GERUNDIO ${NOMES[$i]} | $(date '+%d/%m/%Y %H:%M:%S') ---" >>"$LOG"
  aws_s3 sync "${ORIGENS[$i]}" "${DESTINOS[$i]}" 2>&1 | tee -a "$LOG"
  status="${PIPESTATUS[0]}"
  if [ "$status" -ne 0 ]; then
    echo
    erro "falhou no meio, na pasta ${NOMES[$i]} (${ORIGENS[$i]} → ${DESTINOS[$i]}). Parei aqui."
    if [ "${#CONCLUIDAS[@]}" -gt 0 ]; then
      echo "Já tinham sido $VERBO_PASSADO por completo: ${CONCLUIDAS[*]}" >&2
    else
      echo "Nenhuma pasta foi concluída antes da falha." >&2
    fi
    echo "As pastas seguintes não foram tentadas. Rodar de novo retoma: o sync só transfere o que falta." >&2
    echo "Log: $LOG" >&2
    echo "FALHA na pasta ${NOMES[$i]} em $(date '+%d/%m/%Y %H:%M:%S')" >>"$LOG"
    exit 1
  fi
  CONCLUIDAS+=("${NOMES[$i]}")
done
FIM="$(date +%s)"
DURACAO=$((FIM - INICIO))

echo
echo "=== Concluído ==="
for i in "${!NOMES[@]}"; do
  if [ "${TAMANHOS[$i]}" -ge 0 ]; then
    printf '  %-8s %s  →  %s  (%s)\n' \
      "${NOMES[$i]}" "${ORIGENS[$i]}" "${DESTINOS[$i]}" "$(tamanho_legivel "${TAMANHOS[$i]}")"
  else
    printf '  %-8s %s  →  %s\n' "${NOMES[$i]}" "${ORIGENS[$i]}" "${DESTINOS[$i]}"
  fi
done
if [ "$TOTAL_CONHECIDO" -eq 1 ]; then
  printf '  Total: %s em %02d:%02d:%02d\n' \
    "$(tamanho_legivel "$TOTAL_BYTES")" $((DURACAO / 3600)) $(((DURACAO % 3600) / 60)) $((DURACAO % 60))
else
  printf '  Tempo: %02d:%02d:%02d\n' \
    $((DURACAO / 3600)) $(((DURACAO % 3600) / 60)) $((DURACAO % 60))
fi
echo "  Log: $LOG"
{
  echo "== Concluído em $(date '+%d/%m/%Y %H:%M:%S') | direção: $DIRECAO | duração ${DURACAO}s =="
} >>"$LOG"
