#!/usr/bin/env bash
# baixar-automacoes.sh — instalador das automações do VaultOps (um comando).
#
# Mesmo padrao do pacote automacoes-totvs: cria a pasta automacoesagro
# e baixa dentro dela, ja executaveis:
#   Da página do VaultOps (scripts/):
#     sync-bucket.sh              Sync com bucket (dry-run por padrão)
#     sync-acompanhado.sh         Sync acompanhado (inventário + conferência)
#     replica-volume-bucket.sh    Réplica via bucket (apps/wcmdir/wdk-data)
#     enviar-baixar-bucket.sh     Enviar ou baixar arquivo/pasta do bucket
#   Do pacote automacoes-totvs (mesma fonte do baixar.sh de lá):
#     atualiza-multicultivo.sh    Atualizar Multicultivo
#     atualiza-certificado.sh     Certificado PIMS
#     reinicia-pims.sh            Reiniciar PIMS
#
# Uso (comando único):
#   curl -fLO https://carlloscabrall.github.io/vault-ops/scripts/baixar-automacoes.sh && bash baixar-automacoes.sh
#
# Opções:
#   bash baixar-automacoes.sh --ajuda    mostra esta ajuda
#   bash baixar-automacoes.sh --dry-run  mostra o que seria baixado, sem baixar nada
#
# Se a pasta automacoesagro já existir, os scripts de mesmo nome são
# atualizados (com confirmação) e nenhum outro arquivo é apagado.
# Sem senha e sem dado de cliente: só baixa os scripts públicos.
# Cada arquivo baixado é conferido (shebang + bash -n) antes de valer.
set -uo pipefail

BASE_VAULTOPS="https://carlloscabrall.github.io/vault-ops/scripts"
BASE_TOTVS="https://raw.githubusercontent.com/CarllosCabrall/automacoes-totvs/main"
PASTA="automacoesagro"

# arquivo|base
ARQUIVOS=(
  "sync-bucket.sh|$BASE_VAULTOPS"
  "sync-acompanhado.sh|$BASE_VAULTOPS"
  "replica-volume-bucket.sh|$BASE_VAULTOPS"
  "enviar-baixar-bucket.sh|$BASE_VAULTOPS"
  "atualiza-multicultivo.sh|$BASE_TOTVS"
  "atualiza-certificado.sh|$BASE_TOTVS"
  "reinicia-pims.sh|$BASE_TOTVS"
)

ajuda() {
  cat <<'AJUDA'
Baixar automações do VaultOps — instalador de um comando.

Uso:
  curl -fLO https://carlloscabrall.github.io/vault-ops/scripts/baixar-automacoes.sh && bash baixar-automacoes.sh
  bash baixar-automacoes.sh --dry-run   (só mostra o que baixaria, sem baixar)
  bash baixar-automacoes.sh --ajuda

Baixa para a pasta automacoesagro/ (cria se não existir):
  sync-bucket.sh, sync-acompanhado.sh, replica-volume-bucket.sh,
  enviar-baixar-bucket.sh (da página do VaultOps) e
  atualiza-multicultivo.sh, atualiza-certificado.sh, reinicia-pims.sh
  (do pacote automacoes-totvs). Dá chmod +x em todos.

Se a pasta já existir, pede confirmação antes de atualizar os scripts
de mesmo nome; nenhum outro arquivo é apagado. Sem senha e sem dado
de cliente: só baixa os scripts públicos.
AJUDA
}

case "${1:-}" in
  --ajuda|--help|-h) ajuda; exit 0 ;;
  ''|--dry-run) ;;
  *)
    echo "ERRO: opção desconhecida: $1" >&2
    echo "Use: bash baixar-automacoes.sh --ajuda" >&2
    exit 2
    ;;
esac
if [ "$#" -gt 1 ]; then
  echo "ERRO: passe no máximo uma opção. Use: bash baixar-automacoes.sh --ajuda" >&2
  exit 2
fi

if [ "${1:-}" = "--dry-run" ]; then
  echo "Dry-run: nada será baixado nem alterado."
  echo "Pasta de destino: $(pwd)/$PASTA"
  for item in "${ARQUIVOS[@]}"; do
    arquivo="${item%%|*}"; base="${item#*|}"
    echo "  baixaria $base/$arquivo -> $PASTA/$arquivo (chmod +x)"
  done
  exit 0
fi

if ! command -v curl >/dev/null 2>&1 && ! command -v wget >/dev/null 2>&1; then
  echo "ERRO: não encontrei curl nem wget neste servidor. Instale um dos dois e rode de novo." >&2
  exit 1
fi

# Confirmação antes de alterar: pasta nova ou atualização de scripts existentes.
if [ -d "$PASTA" ]; then
  existentes=()
  for item in "${ARQUIVOS[@]}"; do
    arquivo="${item%%|*}"
    [ -e "$PASTA/$arquivo" ] && existentes+=("$arquivo")
  done
  if [ "${#existentes[@]}" -gt 0 ]; then
    echo "A pasta $PASTA já existe e estes scripts serão atualizados:"
    printf '  %s\n' "${existentes[@]}"
    echo "Nenhum outro arquivo da pasta será apagado."
  else
    echo "A pasta $PASTA já existe; os scripts serão baixados dentro dela."
  fi
else
  echo "Será criada a pasta $PASTA aqui: $(pwd)"
fi
printf 'Baixar agora? [ENTER confirma / n cancela] '
read -r resposta || resposta="n"
case "$resposta" in
  ''|s|S|sim|SIM|Sim|y|Y|yes|YES) ;;
  *) echo "Cancelado. Nada foi baixado nem alterado."; exit 0 ;;
esac

if ! mkdir -p "$PASTA"; then
  echo "ERRO: não foi possível criar/usar a pasta '$PASTA' aqui: $(pwd)" >&2
  echo "Confira se já existe um arquivo com esse nome e se você tem permissão de escrita." >&2
  exit 1
fi

baixar_um() {
  local url="$1" destino="$2"
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL -o "$destino" "$url"
  else
    wget -q -O "$destino" "$url"
  fi
}

falhas=()
for item in "${ARQUIVOS[@]}"; do
  arquivo="${item%%|*}"; base="${item#*|}"
  url="$base/$arquivo"
  temporario="$PASTA/.$arquivo.tmp.$$"
  echo "Baixando $PASTA/$arquivo ..."
  if baixar_um "$url" "$temporario" && [ -s "$temporario" ] \
     && head -n 1 "$temporario" | grep -q '^#!' \
     && bash -n "$temporario"; then
    chmod +x "$temporario"
    mv -f "$temporario" "$PASTA/$arquivo"
    echo "  OK: $PASTA/$arquivo"
  else
    rm -f "$temporario"
    echo "  ERRO ao baixar/conferir $arquivo (o arquivo anterior, se existia, foi mantido)" >&2
    falhas+=("$arquivo")
  fi
done

if [ "${#falhas[@]}" -gt 0 ]; then
  echo "" >&2
  echo "ERRO: não foi possível baixar: ${falhas[*]}" >&2
  echo "Confira a internet do servidor e se os arquivos já foram publicados em:" >&2
  echo "  $BASE_VAULTOPS/" >&2
  echo "  $BASE_TOTVS/" >&2
  echo "Depois rode 'bash baixar-automacoes.sh' de novo. Os demais arquivos não foram apagados." >&2
  exit 1
fi

chmod +x baixar-automacoes.sh 2>/dev/null || true
echo ""
echo "Pronto! Automações em: $(pwd)/$PASTA"
echo ""
echo "Bucket (perguntam bucket, senha e endpoint; dry-run/confirmação antes de transferir):"
echo "  bash $PASTA/sync-bucket.sh              # sync com bucket (só dry-run)"
echo "  bash $PASTA/sync-bucket.sh --executar   # sync com bucket, para valer"
echo "  bash $PASTA/sync-acompanhado.sh --executar"
echo "  bash $PASTA/replica-volume-bucket.sh"
echo "  bash $PASTA/enviar-baixar-bucket.sh"
echo ""
echo "PIMS / Multicultivo:"
echo "  bash $PASTA/atualiza-multicultivo.sh \"<link>\""
echo "  bash $PASTA/atualiza-certificado.sh"
echo "  bash $PASTA/reinicia-pims.sh"
echo ""
echo "Ajuda de cada um: bash $PASTA/<script>.sh --ajuda (certificado: --help)"
