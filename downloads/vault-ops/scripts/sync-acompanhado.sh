#!/usr/bin/env bash
# VaultOps — baixar: curl -fLO https://carlloscabrall.github.io/vault-ops/scripts/baixar-automacoes.sh && bash baixar-automacoes.sh
#   depois: bash automacoesagro/sync-acompanhado.sh
# Sync acompanhado de uma pasta com o bucket, nas duas direcoes, com
# inventario, dry-run, envio e conferencia. Padrao = plano/dry-run.
# Executar: bash sync-acompanhado.sh --executar | So o plano: --plano
# Pergunta e ordem do Carlos:
#   Voce esta baixando para o bucket ou esta enviando?
#   1) Baixando para o bucket   (= pasta local -> bucket)
#   2) Enviando                 (= bucket -> pasta local de destino)
# Depois da direcao, o cadastro nesta ordem: bucket -> senha (invisivel) ->
# endpoint + confirmacao. So depois do cadastro vem o caminho.

# --- Ajuda e validação de argumentos (antes de qualquer pergunta ou envio) ---
case "${1:-}" in
  --ajuda|--help|-h)
    cat <<'AJUDA'
Sync acompanhado — sync com inventário, dry-run, transferência e conferência final.

Uso:
  bash sync-acompanhado.sh            (inventário + dry-run, não transfere)
  bash sync-acompanhado.sh --executar (confirmações, transfere e confere 0 diferenças)
  bash sync-acompanhado.sh --plano    (só mostra o plano, sem perguntas)
  bash sync-acompanhado.sh --ajuda

Segurança: bucket, senha e endpoint são perguntados em toda execução.
A senha fica só na memória desta execução (nunca gravada em arquivo,
nunca vai para o log). Endpoint é confirmado antes de usar. Dry-run
primeiro e confirmação antes de qualquer transferência. Nada é
apagado no destino.
Baixar (comando único, cria a pasta automacoesagro com tudo):
  curl -fLO https://carlloscabrall.github.io/vault-ops/scripts/baixar-automacoes.sh && bash baixar-automacoes.sh
  bash automacoesagro/sync-acompanhado.sh
AJUDA
    exit 0
    ;;
  ''|--executar|--plano) ;;
  *)
    echo "ERRO: opção desconhecida: $1" >&2
    echo "Use: bash sync-acompanhado.sh --ajuda" >&2
    exit 2
    ;;
esac
if [ "$#" -gt 1 ]; then
  echo "ERRO: passe no máximo uma opção. Use: bash sync-acompanhado.sh --ajuda" >&2
  exit 2
fi
# aws CLI precisa existir (o script não instala nada sozinho).
# Exceção: --plano só mostra o plano, não usa bucket nem aws.
if [ "${1:-}" != "--plano" ] && ! command -v aws >/dev/null 2>&1; then
  echo "ERRO: aws CLI não encontrado neste servidor." >&2
  echo "Instale/configure o aws CLI (ou rode num servidor que já tenha) e tente de novo. Nada foi transferido." >&2
  exit 1
fi
set -uo pipefail
LOG="sync-acompanhado-$(date +%Y%m%d-%H%M).log"
registra() { echo "$*" | tee -a "$LOG"; }
if [ "${1:-}" = "--plano" ]; then
  echo "PLANO: 1) direcao (baixando para o bucket ou enviando) -> 2) cadastro bucket -> senha -> endpoint + confirmacao -> 3) caminho (pasta local e pasta no bucket) -> inventario da origem -> destino antes -> dry-run -> confirmacao -> sync -> destino depois -> conferencia (0 diferencas)."
  echo "Nada executado e nenhuma pergunta feita no --plano (nao usa bucket)."
  exit 0
fi
ENDPOINT=""; SENHA=""; NOME_BUCKET=""
limpar_credencial() { unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY SENHA; }
unset AWS_PROFILE AWS_SESSION_TOKEN AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY
trap limpar_credencial EXIT
trap 'echo; echo "Interrompido. Nada alem do que ja tinha sido transferido foi concluido."; exit 130' INT TERM
export AWS_PAGER=""
export AWS_DEFAULT_REGION="${AWS_DEFAULT_REGION:-us-east-1}"

# aws s3 sempre com o endpoint confirmado e a senha so no ambiente do aws.
aws_s3() {
  AWS_ACCESS_KEY_ID="$NOME_BUCKET" AWS_SECRET_ACCESS_KEY="$SENHA" \
    aws s3 "$@" --endpoint-url "$ENDPOINT"
}

# 1) Direcao (primeira pergunta, nas palavras do Carlos)
DIRECAO=""
while [ -z "$DIRECAO" ]; do
  echo "Você está baixando para o bucket ou está enviando?"
  echo "  1) Baixando para o bucket"
  echo "  2) Enviando"
  printf 'Digite 1 ou 2 (ou baixar/enviar): '
  if ! read -r _resp; then echo "ERRO: nenhuma direcao escolhida. Nada foi transferido." >&2; exit 1; fi
  case "$(printf '%s' "$_resp" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')" in
    1|baixar|Baixar|BAIXAR|baixando|Baixando|BAIXANDO|"baixar para o bucket"|"Baixar para o bucket"|"baixando para o bucket"|"Baixando para o bucket")
      DIRECAO="baixando-para-bucket" ;;
    2|enviar|Enviar|ENVIAR|enviando|Enviando|ENVIANDO)
      DIRECAO="enviando" ;;
    *) echo "Opcao invalida: '$_resp'. Digite 1 (baixando para o bucket) ou 2 (enviando)."; echo ;;
  esac
done
if [ "$DIRECAO" = "baixando-para-bucket" ]; then
  echo "Direcao: baixando para o bucket"
else
  echo "Direcao: enviando"
  echo "Atencao: arquivos que ja existirem no destino com o mesmo nome serao atualizados/sobrescritos."
fi
echo

# 2) Cadastro: bucket -> senha (invisivel) -> endpoint + confirmacao
printf 'Qual o bucket? '
read -r _bucket || _bucket=""
BUCKET="$(printf '%s' "$_bucket" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e 's#^s3://##' -e 's:/*$::')"
NOME_BUCKET="${BUCKET%%/*}"
if [ -z "$NOME_BUCKET" ]; then echo "ERRO: bucket vazio. Nada foi transferido." >&2; exit 1; fi
case "$NOME_BUCKET" in *[[:space:]]*) echo "ERRO: bucket com espaco nao e valido: '$NOME_BUCKET'. Nada foi transferido." >&2; exit 1;; esac

printf 'Qual a senha do bucket? '
IFS= read -r -s SENHA || SENHA=""
echo
case "$SENHA" in *[![:space:]]*) ;; *) echo "ERRO: senha vazia. Nada foi transferido." >&2; exit 1;; esac

# Endpoint: perguntado em TODA execucao (a URL pode mudar), com confirmacao.
# Nao confirmar pede de novo; vazio/invalido para sem transferir nada.
# A URL nunca fica gravada no script: so vale nesta execucao.
perguntar_endpoint() {
  local _parada="${1:-Nada foi transferido.}" _digitado _confirma _resto _host
  while true; do
    printf 'Qual a URL do endpoint? '
    if ! read -r _digitado; then
      echo "ERRO: endpoint vazio. $_parada" >&2
      return 1
    fi
    ENDPOINT="$(printf '%s' "$_digitado" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e 's:/*$::')"
    if [ -z "$ENDPOINT" ]; then
      echo "ERRO: endpoint vazio. $_parada" >&2
      return 1
    fi
    _resto=""
    case "$ENDPOINT" in
      http://*) _resto="${ENDPOINT#http://}" ;;
      https://*) _resto="${ENDPOINT#https://}" ;;
    esac
    _host="${_resto%%/*}"
    case "$ENDPOINT" in
      *[[:space:]]*|*'<'*|*'>'*|*'?'*|*'#'*) _host="" ;;
    esac
    case "$_host" in
      ''|*@*)
        echo "ERRO: endpoint invalido: '$ENDPOINT' (precisa ser uma URL http:// ou https://, sem espaco e sem senha na URL). $_parada" >&2
        return 1
        ;;
    esac
    printf 'Endpoint: %s — confirma? (s/N) ' "$ENDPOINT"
    read -r _confirma || _confirma=""
    case "$_confirma" in
      s|S|sim|SIM|Sim|y|Y|yes|YES) return 0 ;;
      *)
        echo "Endpoint nao confirmado. Vamos de novo: confira a URL (ela pode ter mudado)."
        ENDPOINT=""
        ;;
    esac
  done
}
perguntar_endpoint || exit 1

# 3) So depois do cadastro: o caminho (pasta local e pasta no bucket)
printf 'Qual a pasta local? (caminho) '
read -r _local || _local=""
LOCAL="$(printf '%s' "$_local" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e 's:/*$::')"
[ -n "$LOCAL" ] || LOCAL="/"
printf 'Qual a pasta no bucket? (caminho dentro do bucket; ENTER = raiz do bucket) '
read -r _pasta || _pasta=""
PASTA_BUCKET="$(printf '%s' "$_pasta" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e 's#^s3://##' -e 's:^/*::' -e 's:/*$::')"
case "/$PASTA_BUCKET/" in */../*) echo "ERRO: pasta no bucket com '..' nao e valida: $PASTA_BUCKET. Nada foi transferido." >&2; exit 1;; esac
if [ -n "$PASTA_BUCKET" ]; then REMOTO="s3://$BUCKET/$PASTA_BUCKET/"; else REMOTO="s3://$BUCKET/"; fi
if [ "$LOCAL" = "/" ]; then echo "ERRO: nao da para usar a raiz (/) como pasta local. Nada foi transferido." >&2; exit 1; fi
if [ "$DIRECAO" = "baixando-para-bucket" ]; then
  [ -d "$LOCAL" ] || { echo "ERRO: pasta local de origem nao existe: $LOCAL. Nada foi transferido." >&2; exit 1; }
  QTD_LOCAL=$(find "$LOCAL" -type f | wc -l)
  [ "$QTD_LOCAL" -gt 0 ] || { echo "ERRO: pasta local vazia ($LOCAL): sync nao roda. Nada foi transferido." >&2; exit 1; }
  ORIGEM="$LOCAL/"; DESTINO="$REMOTO"
else
  if [ -e "$LOCAL" ] && [ ! -d "$LOCAL" ]; then echo "ERRO: o destino local ja existe e nao e uma pasta: $LOCAL. Nada foi transferido." >&2; exit 1; fi
  ORIGEM="$REMOTO"; DESTINO="$LOCAL/"
fi

registra "== Sync acompanhado | direcao: $DIRECAO | $(date '+%d/%m/%Y %H:%M') =="
registra "Origem: $ORIGEM"
registra "Destino: $DESTINO"
registra "Endpoint confirmado nesta execucao (nao gravado no log)."
registra "-- Inventario da origem --"
if [ "$DIRECAO" = "baixando-para-bucket" ]; then
  registra "Origem local: $(du -sh "$LOCAL" 2>/dev/null | cut -f1), $(find "$LOCAL" -type f | wc -l) arquivos"
else
  aws_s3 ls "$REMOTO" --recursive --summarize 2>&1 | tail -n 3 | tee -a "$LOG" \
    || registra "AVISO: nao consegui inventariar a origem no bucket"
fi
registra "-- Destino antes --"
if [ "$DIRECAO" = "baixando-para-bucket" ]; then
  aws_s3 ls "$REMOTO" --recursive --summarize 2>&1 | tail -n 3 | tee -a "$LOG" \
    || registra "AVISO: destino vazio ou inacessivel antes da transferencia"
elif [ -d "$LOCAL" ]; then
  registra "Destino local atual: $(du -sh "$LOCAL" 2>/dev/null | cut -f1), $(find "$LOCAL" -type f | wc -l) arquivos"
else
  registra "Destino local ainda nao existe: $LOCAL (so sera criado depois da confirmacao, no --executar)"
fi
registra "-- Dry-run (nada transferido) --"
aws_s3 sync "$ORIGEM" "$DESTINO" --dryrun 2>&1 | tee -a "$LOG" \
  || { registra "ERRO no dry-run: nada transferido."; exit 1; }
if [ "${1:-}" != "--executar" ]; then
  registra "So dry-run. Confira origem/destino e rode com --executar para valer. Log: $LOG"; exit 0
fi
shopt -s nocasematch
case "$DESTINO" in *prod*|*prd*) read -r -p "Destino parece PRODUCAO. Digite PRODUCAO: " R; [ "$R" = "PRODUCAO" ] || exit 1;; esac
# Direcao 2 (enviando: bucket -> pasta local) com destino ja ocupado pede
# confirmacao reforcada BAIXAR, igual a replica: o sync atualiza/sobrescreve
# arquivos com o mesmo nome no destino (nada e apagado sem --delete).
if [ "$DIRECAO" = "enviando" ] && [ -d "$LOCAL" ] && [ -n "$(find "$LOCAL" -mindepth 1 -print -quit 2>/dev/null)" ]; then
  echo "Atencao: a pasta de destino ja tem conteudo: $LOCAL"
  echo "Arquivos com o mesmo nome serao atualizados/sobrescritos pelo sync."
  printf 'Para continuar mesmo assim, digite BAIXAR: '
  read -r _reforco || _reforco=""
  case "$(printf '%s' "$_reforco" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')" in
    BAIXAR|Baixar|baixar) ;;
    *) echo "Cancelado na confirmacao reforcada. Nada foi transferido. Log: $LOG"; exit 1 ;;
  esac
fi
read -r -p "Executar de verdade? [digite SIM] " R; [ "$R" = "SIM" ] || { registra "Cancelado. Nada foi transferido."; exit 1; }
# Destino local inexistente so e criado agora, depois das confirmacoes.
if [ "$DIRECAO" = "enviando" ] && [ ! -d "$LOCAL" ]; then
  mkdir -p -- "$LOCAL" || { registra "ERRO: nao consegui criar a pasta de destino: $LOCAL. Nada foi transferido."; exit 1; }
  registra "Pasta de destino criada: $LOCAL"
fi
aws_s3 sync "$ORIGEM" "$DESTINO" 2>&1 | tee -a "$LOG" \
  || { registra "ERRO durante o sync ($ORIGEM -> $DESTINO): confira $LOG; rodar de novo retoma do que falta."; exit 1; }
registra "-- Destino depois --"
if [ "$DIRECAO" = "baixando-para-bucket" ]; then
  aws_s3 ls "$REMOTO" --recursive --summarize 2>&1 | tail -n 3 | tee -a "$LOG"
else
  registra "Destino local: $(du -sh "$LOCAL" 2>/dev/null | cut -f1), $(find "$LOCAL" -type f | wc -l) arquivos"
fi
CONFERENCIA="conferencia-sync-$(date +%Y%m%d-%H%M).txt"
aws_s3 sync "$ORIGEM" "$DESTINO" --dryrun > "$CONFERENCIA" 2>&1 \
  || { registra "ERRO na conferencia final: nao de como concluido. Veja $CONFERENCIA"; exit 1; }
RESTO=$(grep -c . "$CONFERENCIA" || true)
registra "Conferencia final: $RESTO item(ns) ainda diferem (esperado 0)."
[ "$RESTO" -eq 0 ] || { registra "ATENCAO: ainda ha diferenca; nao de como concluido."; exit 1; }
registra "RESUMO P/ TICKET: sync $ORIGEM -> $DESTINO concluido e conferido em $(date '+%d/%m/%Y %H:%M'). Log: $LOG"
