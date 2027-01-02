# Neo DEVOPS — Suas automações prontas no seu terminal

Cofre pessoal de automações, comandos e passo a passos do Carlos, com cara de
DevOps: futurista, fundo Matrix animado com fumaça e rastro luminoso onde o
cursor passa, feito para colar e salvar em segundos.

**Usar:** https://carlloscabrall.github.io/vault-ops/

## Como funciona

- **Primeiro acesso:** crie a senha do cofre. Ela cifra tudo no seu navegador
  (PBKDF2 + AES-GCM, IndexedDB) e nunca sai do aparelho. Sem a senha, o cofre
  não abre — não existe recuperação. Guarde a senha e exporte backup.
- **Login:** senha + "lembrar de mim" (sessão de 7 dias neste aparelho, sem
  guardar a senha em texto puro). Botão Bloquear encerra a sessão.
- **Salvar automação:** botão Nova automação → título, o que ela faz, cole o
  código/comando, linguagem e passo a passo. Buscar, favoritar, copiar em
  1 clique, baixar como arquivo, duplicar, lixeira e histórico de versões
  incluídos. Os contadores mostram o que você já tem guardado.
- **Só Automação:** uma lista única com as **8 automações** (processos do
  PIMS/pacote automacoes-totvs e tudo que usa bucket). Item pessoal criado
  por você entra na mesma lista. Na migração de cofres antigos, os itens que
  não são uma das 8 nem pessoais vão para a lixeira (nada é apagado de vez,
  dá para restaurar).
- **Já vem com 8 itens** (pacote automacoes-totvs: download + os 3 scripts;
  e os 4 de bucket): réplica **via bucket** nas duas direções (primeira
  pergunta: **"Você está baixando para o bucket ou está enviando?"** — 1 =
  origem → bucket, 2 = bucket → destino; depois o cadastro nesta ordem:
  bucket, senha e **endpoint — "Qual a URL do endpoint?" com confirmação,
  porque a URL pode mudar** — e só então apps/wcmdir/wdk-data; dry-run, log
  e resumo, sem gravar a senha no servidor) + enviar ou baixar qualquer
  arquivo/pasta e sync com bucket nas duas direções (mesma pergunta e mesma
  ordem em tudo que usa bucket). Descrições resumidas em todos. Edite ou
  apague como quiser; nenhum dado de cliente no seed (só placeholders).
- **Executáveis baixáveis:** mesmo padrão do pacote automacoes-totvs —
  comando único de download cria a pasta `automacoesagro` com os scripts já
  executáveis, e cada card roda simples depois. Os 4 de bucket são arquivos
  `.sh` de verdade em [`scripts/`](scripts/); o instalador
  `baixar-automacoes.sh` baixa as 7 automações de uma vez para
  `automacoesagro/` (os 4 de bucket + os 3 do pacote automacoes-totvs):
  `curl -fLO https://carlloscabrall.github.io/vault-ops/scripts/baixar-automacoes.sh && bash baixar-automacoes.sh`
  e depois, por exemplo, `bash automacoesagro/replica-volume-bucket.sh`. Nenhum executável guarda credencial: bucket, senha
  (invisível, só na memória) e endpoint são perguntados em toda execução,
  com dry-run e confirmação antes de transferir.
- **Atalhos por situação:** "O que está acontecendo?" abre direto a
  automação certa; favoritos e recentes logo abaixo. Teclado: `/` busca,
  `N` nova automação, `Esc` limpa.
- **Busca por intenção:** escreva do seu jeito ("réplica", "sync bucket",
  "certificado", "Multicultivo", "PIMS") e a automação certa sobe no topo,
  com sugestões enquanto digita.
- **Assistente direto:** orbe no canto — descreva o que precisa ("réplica",
  "enviar pro bucket") e ele responde só com o que fazer, em passos
  numerados na ordem (no máximo 3, com Abrir/Copiar; aviso de 1 linha só em
  passo destrutivo). São regras locais sobre o próprio cofre, offline, nada
  sai do aparelho.
- **Cofre vivo:** chuva Matrix atrás da fumaça (forte no login, discreta
  dentro do cofre), rastro luminoso seguindo mouse/toque sem travar clique
  nem rolagem, terminal digitando comandos do acervo, cards em cascata e
  contadores animados (pausa em aba oculta; movimento reduzido desliga).
- **Vídeos animados (8):** botão **▶ Vídeo** na barra de ações das **8
  automações**; automação pessoal nova não tem vídeo. Terminal simulado
  digitando o comando/perguntas na ordem real (nos de bucket, o download por
  `curl` e depois a direção e o cadastro bucket → senha → endpoint com
  confirmação), legenda grande em pt-BR, destaque do que olhar e fechamento
  "o que você faz com isso"; controles de pausar, repetir, avançar cena e
  velocidade, tudo dentro do cofre, sem rede e sem tocar nos dados (saídas
  inventadas, sem cliente/host/senha).
- **Como executar:** ao abrir um item, comando solto (como os `curl` de
  download) mostra só "cole direto no terminal e pressione ENTER"; script
  Bash completo colado por você mostra o bloco **"Como executar esta
  automação"** (`vi nome.sh` → pressione `i`, cole o código, `ESC`, `:wq` →
  `chmod +x nome.sh` → `./nome.sh`, com botões de copiar); checklist/texto
  não recebe guia indevido. Vale também para item pessoal novo, pela
  classificação do conteúdo.
- **Backup:** Ajuda / backup → Exportar (arquivo continua cifrado, abre com a
  mesma senha) e Importar para restaurar ou trocar de aparelho.

## Onde ficam os dados

Hoje, cifrados **neste navegador** (GitHub Pages é estático, sem servidor).
Limpar os dados do navegador apaga o cofre daqui — por isso o backup.

## Nuvem gratuita (opcional, quando quiser sincronizar)

A camada para o Supabase free está pronta em [`supabase/`](supabase/):
`schema.sql` (tabelas + RLS, payload cifrado no cliente) e `GUIA-NUVEM.md`
com o passo a passo. A conta/projeto só o Carlos pode criar; até lá, o
Neo DEVOPS **não sincroniza** entre aparelhos — backup exportado/importado é o
caminho. Nunca coloque `service_role` no site; a anon key é pública por
design e quem protege é o RLS + a cifra no cliente.

## Código

`index.html` único e autossuficiente (sem dependências externas) + os
executáveis em `scripts/`, publicados também em `/vault-ops/` no GitHub
Pages. Repo próprio sugerido para o futuro: `vault-ops`.
