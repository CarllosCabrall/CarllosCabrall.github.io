#!/usr/bin/env bash
# VaultOps — baixar: curl -fLO https://carlloscabrall.github.io/vault-ops/scripts/baixar-automacoes.sh && bash baixar-automacoes.sh
#   depois: bash automacoesagro/enviar-baixar-bucket.sh
# Baixar qualquer arquivo ou pasta para o bucket temporário, ou enviar do
# bucket para um caminho local, só informando o caminho.
# Pergunta e ordem do Carlos:
#   Você está baixando para o bucket ou está enviando?
#   1) Baixando para o bucket   (= caminho local -> bucket)
#   2) Enviando                 (= bucket -> caminho local de destino)
# Depois da direção, o cadastro nesta ordem: bucket -> senha (invisível) ->
# endpoint + confirmação. Só depois do cadastro vem o caminho.
# A senha fica só na memória desta execução, nunca gravada no servidor.
# Uso: bash enviar-baixar-bucket.sh

# Endpoint: NUNCA gravado aqui. No cadastro (bucket -> senha -> endpoint), o
# script pergunta "Qual a URL do endpoint?" em toda execução e pede
# confirmação ("Endpoint: <endpoint> — confirma? (s/N)"), porque a URL pode
# mudar. Não confirmar pede de novo; vazio/inválido para sem transferir nada.

# --- Ajuda e validação de argumentos (antes de qualquer pergunta ou envio) ---
case "${1:-}" in
  --ajuda|--help|-h)
    cat <<'AJUDA'
Enviar ou baixar arquivo — qualquer arquivo ou pasta entre o servidor e o bucket.

Uso:
  bash enviar-baixar-bucket.sh   (pergunta direção, bucket, senha, endpoint e caminho;
                                   dry-run primeiro e confirmação antes de transferir)
  bash enviar-baixar-bucket.sh --ajuda

Segurança: bucket, senha e endpoint são perguntados em toda execução.
A senha fica só na memória desta execução (nunca gravada em arquivo,
nunca vai para o log). Endpoint é confirmado antes de usar. Dry-run
primeiro e confirmação antes de qualquer transferência. Nada é
apagado no destino.
Baixar (comando único, cria a pasta automacoesagro com tudo):
  curl -fLO https://carlloscabrall.github.io/vault-ops/scripts/baixar-automacoes.sh && bash baixar-automacoes.sh
  bash automacoesagro/enviar-baixar-bucket.sh
AJUDA
    exit 0
    ;;
  '') ;;
  *)
    echo "ERRO: opção desconhecida: $1" >&2
    echo "Use: bash enviar-baixar-bucket.sh --ajuda" >&2
    exit 2
    ;;
esac
if [ "$#" -gt 1 ]; then
  echo "ERRO: passe no máximo uma opção. Use: bash enviar-baixar-bucket.sh --ajuda" >&2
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

# Endpoint: perguntado em TODA execução (a URL pode mudar), com confirmação,
# como última parte do cadastro (bucket -> senha -> endpoint).
# Não confirmar pede de novo; vazio/inválido para sem transferir nada.
# A URL nunca fica gravada no script: só vale nesta execução.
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
  if [ -d "$1" ]; then
    bytes="$(du -sb -- "$1" 2>/dev/null | cut -f1)"
  else
    bytes="$(stat -c %s -- "$1" 2>/dev/null)"
  fi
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
tamanho_bucket() {
  local total
  total="$(aws_s3 ls "s3://$BUCKET/$1" --recursive --summarize 2>/dev/null \
    | awk -F':[[:space:]]*' '/^Total Size:/ { v = $2 } END { if (v != "") print v }')" || return 1
  case "$total" in
    ''|*[!0-9]*) return 1 ;;
  esac
  printf '%s' "$total"
}

# A pasta de destino ("enviando") já tem conteúdo?
destino_tem_conteudo() {
  local achado
  achado="$(find "$1" -mindepth 1 -maxdepth 1 -print -quit 2>/dev/null)" || return 0
  [ -n "$achado" ]
}

echo "=== Bucket: baixar para o bucket ou enviar ==="
echo

# --- 1: direção (primeira pergunta, nas palavras do Carlos) ---
# 1) Baixando para o bucket = caminho local -> bucket
# 2) Enviando               = bucket -> caminho local de destino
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
  echo "Direção: baixando para o bucket"
else
  VERBO_GERUNDIO="Enviando"
  echo "Direção: enviando"
  echo "Atenção: se já existir arquivo com o mesmo nome no destino, ele será"
  echo "atualizado/sobrescrito. Nada é apagado no destino."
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
# no caminho no bucket (o prefixo pode ter espaço; o nome do bucket, não).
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

# --- 5: só depois do cadastro — o caminho (arquivo ou pasta) ---
if [ "$DIRECAO" = "baixando-para-bucket" ]; then
  printf 'O que quer baixar para o bucket? (caminho, ex.: /volume/log) '
  read -r DIGITADO || DIGITADO=""
  LOCAL="$(limpar_caminho "$DIGITADO")"
  if [ -z "$LOCAL" ]; then
    erro "nenhum caminho informado. Nada foi transferido."
    exit 1
  fi
  LOCAL="$(caminho_absoluto "$LOCAL")"
  if [ "$LOCAL" = "/" ]; then
    erro "não dá para baixar a raiz (/) para o bucket. Informe um arquivo ou uma pasta. Nada foi transferido."
    exit 1
  fi
  if [ -d "$LOCAL" ]; then
    TIPO="pasta"
  elif [ -f "$LOCAL" ]; then
    TIPO="arquivo"
  elif [ -e "$LOCAL" ]; then
    erro "isso não é arquivo nem pasta (link quebrado, socket, dispositivo?): $LOCAL"
    echo "Nada foi transferido." >&2
    exit 1
  else
    erro "o caminho não existe: $LOCAL"
    echo "Confira o caminho e rode de novo. Nada foi transferido." >&2
    exit 1
  fi
  # Preserva o nome no bucket: /volume/log -> s3://bucket/log/ ;
  # /volume/x.txt -> s3://bucket/x.txt
  NOME="${LOCAL##*/}"
  ORIGEM="$LOCAL"
  if [ "$TIPO" = "pasta" ]; then
    DESTINO="s3://$BUCKET/$NOME/"
  else
    DESTINO="s3://$BUCKET/$NOME"
  fi
  BYTES="$(tamanho_bytes "$LOCAL")"
  TAMANHO_TXT="$(tamanho_legivel "$BYTES")"
else
  printf 'O que quer enviar? (caminho no bucket, ex.: log/ ou log/arquivo.txt) '
  read -r DIGITADO || DIGITADO=""
  CAMINHO_BRUTO="$(limpar_caminho "$DIGITADO")"
  CAMINHO_BRUTO="${CAMINHO_BRUTO#s3://}"
  # Se colarem s3://bucket/caminho, tira o nome do bucket da frente.
  case "$CAMINHO_BRUTO" in
    "$NOME_BUCKET"/*) CAMINHO_BRUTO="${CAMINHO_BRUTO#"$NOME_BUCKET"/}" ;;
  esac
  # Barra no fim = pasta; sem barra = arquivo.
  case "$DIGITADO" in
    */) TIPO="pasta" ;;
    *) TIPO="arquivo" ;;
  esac
  CAMINHO_BUCKET="$CAMINHO_BRUTO"
  while [ "${CAMINHO_BUCKET#/}" != "$CAMINHO_BUCKET" ]; do
    CAMINHO_BUCKET="${CAMINHO_BUCKET#/}"
  done
  if [ -z "$CAMINHO_BUCKET" ]; then
    erro "nenhum caminho no bucket informado. Nada foi transferido."
    exit 1
  fi
  case "/$CAMINHO_BUCKET/" in
    */../*)
      erro "caminho no bucket com '..' não é válido: $CAMINHO_BUCKET. Nada foi transferido."
      exit 1
      ;;
  esac
  NOME="${CAMINHO_BUCKET##*/}"
  PADRAO_DESTINO="/volume/$NOME"
  printf 'Confirme o caminho [%s]: ' "$PADRAO_DESTINO"
  read -r DIGITADO_DESTINO || DIGITADO_DESTINO=""
  LOCAL="$(limpar_caminho "$DIGITADO_DESTINO")"
  [ -n "$LOCAL" ] || LOCAL="$PADRAO_DESTINO"
  LOCAL="$(caminho_absoluto "$LOCAL")"
  if [ "$LOCAL" = "/" ]; then
    erro "não dá para usar a raiz (/) como destino. Nada foi transferido."
    exit 1
  fi
  if [ "$TIPO" = "pasta" ]; then
    if [ -e "$LOCAL" ] && [ ! -d "$LOCAL" ]; then
      erro "o destino já existe e não é uma pasta: $LOCAL"
      echo "Confira o caminho e rode de novo. Nada foi transferido." >&2
      exit 1
    fi
    ORIGEM="s3://$BUCKET/$CAMINHO_BUCKET/"
    DESTINO="$LOCAL"
  else
    # Destino sendo uma pasta existente = arquivo dentro dela, com o mesmo nome.
    if [ -d "$LOCAL" ]; then
      LOCAL="$LOCAL/$NOME"
    fi
    ORIGEM="s3://$BUCKET/$CAMINHO_BUCKET"
    DESTINO="$LOCAL"
  fi
  if BYTES="$(tamanho_bucket "$CAMINHO_BUCKET")"; then
    TAMANHO_TXT="$(tamanho_legivel "$BYTES")"
    if [ "$BYTES" -eq 0 ]; then
      TAMANHO_TXT="$TAMANHO_TXT — atenção: vazio ou inexistente no bucket"
    fi
  else
    BYTES="-1"
    TAMANHO_TXT="tamanho no bucket não calculado"
  fi
fi

# --- Resumo (com a seta da direção) ---
echo
if [ "$DIRECAO" = "baixando-para-bucket" ]; then
  echo "Resumo (baixando para o bucket):"
else
  echo "Resumo (enviando):"
fi
echo "  $TIPO: $ORIGEM  ($TAMANHO_TXT)  →  $DESTINO"
echo "  Endpoint: $ENDPOINT"
echo "  Nada é apagado no destino: só adiciona/atualiza, sem apagar nada."
echo

# Log datado (sem senha). Se a pasta atual estiver dentro da pasta local
# envolvida, usa /tmp para o log não entrar na transferência.
LOG="enviar-baixar-bucket-$(date +%Y%m%d-%H%M%S).log"
if [ "$TIPO" = "pasta" ]; then
  case "$PWD/" in
    "$LOCAL"/*) LOG="${TMPDIR:-/tmp}/$LOG" ;;
  esac
fi
if ! ( : >>"$LOG" ) 2>/dev/null; then
  LOG="${TMPDIR:-/tmp}/enviar-baixar-bucket-$(date +%Y%m%d-%H%M%S).log"
fi
{
  echo "== Bucket | direção: $DIRECAO | $(date '+%d/%m/%Y %H:%M:%S') =="
  echo "$TIPO: $ORIGEM ($TAMANHO_TXT) → $DESTINO"
  echo "Endpoint confirmado nesta execução (não gravado no log)."
} >>"$LOG"

# --- Dry-run primeiro: mostra o que seria transferido, sem transferir nada ---
echo "Dry-run (simulação, nada é transferido ainda):"
echo "--- dry-run ---" >>"$LOG"
if [ "$TIPO" = "pasta" ]; then
  aws_s3 sync "$ORIGEM" "$DESTINO" --dryrun 2>&1 | tee -a "$LOG"
else
  aws_s3 cp "$ORIGEM" "$DESTINO" --dryrun 2>&1 | tee -a "$LOG"
fi
status="${PIPESTATUS[0]}"
if [ "$status" -ne 0 ]; then
  erro "o dry-run falhou (bucket, senha, endpoint ou rede?)."
  echo "Nada foi transferido. Confira o log: $LOG" >&2
  echo "FALHA no dry-run em $(date '+%d/%m/%Y %H:%M:%S')" >>"$LOG"
  exit 1
fi
echo

# --- Enviando para destino que já tem conteúdo: confirmação reforçada ---
if [ "$DIRECAO" = "enviando" ]; then
  REFORCO=""
  if [ "$TIPO" = "pasta" ] && [ -d "$LOCAL" ] && destino_tem_conteudo "$LOCAL"; then
    REFORCO="a pasta de destino $LOCAL já tem conteúdo e arquivos com o mesmo nome serão atualizados/sobrescritos"
  elif [ "$TIPO" = "arquivo" ] && [ -e "$LOCAL" ]; then
    REFORCO="o arquivo de destino $LOCAL já existe e será atualizado/sobrescrito"
  fi
  if [ -n "$REFORCO" ]; then
    echo "Confirmação reforçada: $REFORCO."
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
if [ "$DIRECAO" = "baixando-para-bucket" ]; then
  PERGUNTA_FINAL="Baixar para o bucket agora?"
elif [ "$TIPO" = "pasta" ] && [ ! -e "$LOCAL" ]; then
  PERGUNTA_FINAL="Enviar agora? (o destino ainda não existe e será criado agora)"
else
  PERGUNTA_FINAL="Enviar agora?"
fi
printf '%s (s/N) ' "$PERGUNTA_FINAL"
read -r CONFIRMA || CONFIRMA=""
case "$CONFIRMA" in
  s|S|sim|SIM|Sim|y|Y|yes|YES) ;;
  *)
    echo "Cancelado. Nada foi transferido (foi só o dry-run) e nenhuma pasta foi criada. Log: $LOG"
    echo "Cancelado na confirmação final em $(date '+%d/%m/%Y %H:%M:%S')" >>"$LOG"
    exit 0
    ;;
esac

# --- Destino inexistente só é criado agora, depois da confirmação final ---
if [ "$DIRECAO" = "enviando" ]; then
  if [ "$TIPO" = "pasta" ]; then
    PASTA_CRIAR="$LOCAL"
  else
    PASTA_CRIAR="$(dirname -- "$LOCAL")"
  fi
  if [ ! -d "$PASTA_CRIAR" ]; then
    if ! mkdir -p -- "$PASTA_CRIAR"; then
      erro "não consegui criar a pasta de destino: $PASTA_CRIAR"
      echo "Nada foi enviado ainda. Confira permissão/caminho e rode de novo. Log: $LOG" >&2
      echo "FALHA ao criar destino $PASTA_CRIAR em $(date '+%d/%m/%Y %H:%M:%S')" >>"$LOG"
      exit 1
    fi
    echo "Pasta de destino criada: $PASTA_CRIAR"
    echo "Destino criado: $PASTA_CRIAR" >>"$LOG"
  fi
fi

# --- Transferência com progresso (nunca apaga nada no destino) ---
INICIO="$(date +%s)"
echo
echo "$VERBO_GERUNDIO $ORIGEM → $DESTINO ..."
echo "--- $VERBO_GERUNDIO | $(date '+%d/%m/%Y %H:%M:%S') ---" >>"$LOG"
if [ "$TIPO" = "pasta" ]; then
  aws_s3 sync "$ORIGEM" "$DESTINO" 2>&1 | tee -a "$LOG"
else
  aws_s3 cp "$ORIGEM" "$DESTINO" 2>&1 | tee -a "$LOG"
fi
status="${PIPESTATUS[0]}"
if [ "$status" -ne 0 ]; then
  echo
  erro "falhou no meio da transferência de $ORIGEM → $DESTINO. Parei aqui; não considere concluído."
  echo "Rodar de novo retoma: o sync só transfere o que falta (arquivo único é retransferido)." >&2
  echo "Log: $LOG" >&2
  echo "FALHA na transferência em $(date '+%d/%m/%Y %H:%M:%S')" >>"$LOG"
  exit 1
fi
FIM="$(date +%s)"
DURACAO=$((FIM - INICIO))

echo
echo "=== Concluído ==="
printf '  %s (%s) → %s em %02d:%02d:%02d\n' \
  "$ORIGEM" "$TAMANHO_TXT" "$DESTINO" \
  $((DURACAO / 3600)) $(((DURACAO % 3600) / 60)) $((DURACAO % 60))
echo "  Log: $LOG"
echo "== Concluído em $(date '+%d/%m/%Y %H:%M:%S') | direção: $DIRECAO | $TAMANHO_TXT | duração ${DURACAO}s ==" >>"$LOG"
