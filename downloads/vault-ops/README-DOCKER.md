# Neo DEVOPS no Docker

O Neo é uma página estática (um `index.html` único). O Docker só serve essa
página com nginx leve, sem root. Não tem backend nem banco.

**Limite honesto:** os dados do cofre continuam no navegador de cada pessoa
(IndexedDB cifrado com a senha dela). O container não guarda script nenhum.
Backup continua sendo exportar/importar pelo próprio Neo.

> **Trocando de endereço?** O cofre é por origem (domínio/porta): ao sair do
> GitHub Pages para a TCloud, exporte o backup no endereço antigo e importe
> no novo — senão o Neo abre com um cofre vazio/novo. E os comandos de
download dos cards continuam apontando para o GitHub Pages.

**HTTPS é obrigatório para o cofre funcionar:** a criptografia do navegador
(WebCrypto) só roda em `localhost` ou HTTPS. Se subir na TCloud em HTTP puro
(IP ou host sem certificado), a página abre mas o cofre não destrava.
Sirva atrás de HTTPS (proxy/ingress da TCloud com certificado).

## Arquivos

Ficam ao lado do `index.html` (no repo: `downloads/vault-ops/`):

- `Dockerfile` — imagem nginx-unprivileged (Alpine), porta via variável `PORT`
- `default.conf.template` — config do nginx (CSP igual à do app, gzip, cache)
- `docker-compose.yml` — subir com um comando
- `.dockerignore` — contexto de build enxuto

## Rodar local

De dentro da pasta (`downloads/vault-ops/`):

```bash
docker compose up -d --build
```

Abre http://localhost:8080 — parar: `docker compose down`.

Sem Compose:

```bash
docker build -t neo-devops .
docker run -d --name neo-devops -p 8080:8080 --restart unless-stopped neo-devops
```

## Trocar a porta

```bash
PORT=9000 docker compose up -d --build   # abre em http://localhost:9000
```

Ou só muda o lado do host: `docker run -p 9000:8080 ...`.
Porta menor que 1024 (ex.: 80) não funciona dentro do container, porque o
nginx roda sem root — nesse caso mapeie `-p 80:8080` no host/proxy.

## Subir na TCloud

Não conheço o painel da sua TCloud, então são os dois caminhos genéricos —
escolha o que ela oferece:

**A) Build no próprio servidor** (se você tem acesso SSH/host com Docker):

```bash
git clone https://github.com/CarllosCabrall/CarllosCabrall.github.io.git
cd CarllosCabrall.github.io/downloads/vault-ops
docker compose up -d --build
```

Depois aponte o domínio/proxy HTTPS da TCloud para a porta do container
(8080 ou a que você definiu em `PORT`).

**B) Registry** (se a TCloud só recebe imagem pronta): você precisa de um
registry seu (Docker Hub, GHCR etc.) — a imagem não sobe sozinha.

```bash
docker build -t SEU_REGISTRY/neo-devops:latest .
docker push SEU_REGISTRY/neo-devops:latest
# lá na TCloud: pull da imagem, PORT definida, porta exposta atrás de HTTPS
```

## Atualizar a versão

Nova versão = novo `index.html` na pasta. Rebuilda e recria:

```bash
git pull                    # ou copie o index.html novo para a pasta
docker compose up -d --build
```

O nginx manda `Cache-Control: no-cache` no `index.html`, então o navegador
pega a versão nova sem precisar limpar cache.

## Se der problema

- Container não sobe com `read_only` na sua versão do Docker: apague as
  linhas `read_only` e `tmpfs` do `docker-compose.yml` e suba de novo.
- Página abre mas o cofre não destrava: quase certo que está em HTTP puro.
  Precisa de HTTPS (ou testar em `localhost`).
- Ver saúde/logs: `docker ps` (coluna STATUS mostra `healthy`),
  `docker logs neo-devops`.
