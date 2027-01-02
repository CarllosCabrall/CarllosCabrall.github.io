# Neo DEVOPS — imagem Docker (só serve a página estática)
#
# Contexto de build: a pasta onde este Dockerfile fica AO LADO do index.html
# (no repo: downloads/vault-ops/). Build de dentro dessa pasta:
#   docker build -t neo-devops .
# Ou da raiz do repo, apontando o contexto para a pasta certa:
#   docker build -t neo-devops -f downloads/vault-ops/Dockerfile downloads/vault-ops
#
# Base: nginx oficial "unprivileged" (roda como usuário não-root, uid 101).
# Porta configurável em runtime pela variável PORT (padrão 8080): o
# entrypoint da imagem renderiza default.conf.template com envsubst.
# Como não é root, PORT precisa ser >= 1024.

FROM nginxinc/nginx-unprivileged:1.27-alpine

LABEL org.opencontainers.image.title="Neo DEVOPS" \
      org.opencontainers.image.description="Cofre de automações do Carlos — página estática servida por nginx (dados ficam cifrados no navegador)" \
      org.opencontainers.image.source="https://github.com/CarllosCabrall/CarllosCabrall.github.io"

# PORT: porta que o nginx escuta dentro do container.
# NGINX_ENVSUBST_FILTER: só substitui ${PORT} no template, sem tocar nas
# variáveis do próprio nginx ($uri, $host etc.).
ENV PORT=8080 \
    NGINX_ENVSUBST_FILTER=^PORT$

# Template do nginx -> o entrypoint gera /etc/nginx/conf.d/default.conf
COPY default.conf.template /etc/nginx/templates/default.conf.template

# O app inteiro é este arquivo único (HTML+CSS+JS embutidos).
COPY index.html /usr/share/nginx/html/index.html

# Opcional: servir também a pasta scripts/ pelo container. Hoje os comandos
# de download dos cards apontam para o GitHub Pages e continuam funcionando
# sem isso. Para ativar: descomente a linha abaixo E a linha "!scripts/**"
# no .dockerignore.
# COPY scripts/ /usr/share/nginx/html/scripts/

# Não-root (já é o padrão desta imagem; explícito aqui para ficar claro).
USER 101

# Só metadado: quem manda é a variável PORT.
EXPOSE 8080

# busybox wget já vem no Alpine. Segue a PORT configurada.
HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
    CMD wget -q -O /dev/null "http://127.0.0.1:${PORT}/healthz" || exit 1

# CMD/ENTRYPOINT herdados da imagem base (nginx em foreground).
