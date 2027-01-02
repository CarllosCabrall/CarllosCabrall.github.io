# VaultOps — Cofre de Scripts

Cofre pessoal de scripts, comandos e passo a passos do Carlos, com cara de DevOps:
futurista, fundo Matrix animado com fumaça e rastro luminoso onde o cursor
passa, feito para colar e salvar em segundos.

**Usar:** https://carlloscabrall.github.io/vault-ops/

## Como funciona

- **Primeiro acesso:** crie a senha do cofre. Ela cifra tudo no seu navegador
  (PBKDF2 + AES-GCM, IndexedDB) e nunca sai do aparelho. Sem a senha, o cofre
  não abre — não existe recuperação. Guarde a senha e exporte backup.
- **Login:** senha + "lembrar de mim" (sessão de 7 dias neste aparelho, sem
  guardar a senha em texto puro). Botão Bloquear encerra a sessão.
- **Salvar script:** botão Novo script → título, o que ele faz, cole o código,
  linguagem, categoria, tags e passo a passo. Buscar, filtrar, favoritar,
  copiar em 1 clique, baixar como arquivo, duplicar, lixeira e histórico de
  versões incluídos. Os contadores mostram o que você já tem guardado.
- **Três abas:** **⚙ Automações** (22 processos e scripts completos),
  **>_ Comandos do dia a dia** (20 comandos simples, tipo `df -h`: abriu,
  copiou, rodou, acabou) e **$_ Comandos básicos** (98 comandos para quem
  está começando, com o que faz, exemplo e cuidado na descrição), com
  contador em cada uma (`Alt+1`/`Alt+2`/`Alt+3` trocam). A busca acha nas
  três e cada resultado mostra o selo da aba; ao criar/editar, o seletor
  "Onde guardar?" decide onde o item mora.
- **Já vem com 140 itens** (22 automações + 20 comandos do dia a dia + 98
  comandos básicos): pacote automacoes-totvs (download + os 3 scripts),
  diag-servidor.sh, comandos Linux do dia a dia (log, disco, Java pesado,
  porta ocupada, certificado, backup…) e o acervo Fluig enxuto: atualização
  e reinício do Fluig, réplica produção → dev **via bucket** nas duas
  direções (primeira pergunta: **"Você está baixando para o bucket ou está
  enviando?"** — 1 = origem → bucket, 2 = bucket → destino; depois o
  cadastro nesta ordem: bucket, senha e **endpoint — "Qual a URL do
  endpoint?" com confirmação, porque a URL pode mudar** — e só então
  apps/wcmdir/wdk-data; dry-run, log e resumo, sem gravar a senha no
  servidor) + baixar para o bucket ou enviar qualquer arquivo/pasta e sync
  com bucket nas duas direções (mesma pergunta e mesma ordem em tudo que
  usa bucket). Descrições resumidas em todos ("o que faz + use quando…").
  Edite ou apague como quiser; nenhum dado de cliente no seed (só
  placeholders). Cofre já criado recebe os itens novos (inclusive os 98
  básicos) uma única vez ao desbloquear, sem duplicar, sem ressuscitar
  excluídos e sem sobrescrever edição sua; na limpa do acervo, os 57 itens
  removidos do cofre antigo vão para a lixeira (nada é apagado de vez) e
  item pessoal/duplicado fica intacto.
- **Atalhos por situação:** "O que está acontecendo?" — cliente reclamou
  de lentidão, disco cheio, erro no log, serviço caiu, certificado
  vencendo, site não responde (e mais situações) abrem direto o script
  certo ou o assistente com a ordem de investigação; favoritos e recentes
  logo abaixo. Teclado: `/` busca, `N` novo script, `Esc` limpa.
- **Busca por descrição:** escreva do seu jeito ("ver log", "disco cheio",
  "atualizar fluig", "usuários ativos", "pedir backup") e o script certo
  sobe no topo, com sugestões enquanto digita.
- **Assistente direto:** orbe no canto — descreva o problema ("disco
  cheio", "réplica", "enviar pro bucket") e ele responde só com o que fazer,
  em passos numerados na ordem (no máximo 3, com Abrir/Copiar e o selo da
  aba; aviso de 1 linha só em passo destrutivo). É inteligência local
  (regras + sinônimos + ranking sobre o próprio cofre), offline, nada sai
  do aparelho; não é um LLM na nuvem.
- **Cofre vivo:** chuva Matrix atrás da fumaça (forte no login, discreta
  dentro do cofre), rastro luminoso seguindo mouse/toque sem travar clique
  nem rolagem, terminal digitando comandos do acervo, cards em cascata e
  contadores animados (pausa em aba oculta; movimento reduzido desliga).
- **Vídeos animados (42):** botão **▶ Vídeo** na barra de ações dos **42
  itens antigos** (22 automações + 20 comandos do dia a dia); os 98
  comandos básicos não têm vídeo, só descrição/exemplo/cuidado. Terminal simulado digitando o
  comando/perguntas na ordem real do script (nos de bucket, a direção e o
  cadastro bucket → senha → endpoint com confirmação; nos scripts Bash, a
  cena "Como executar" com `vi` → colar → `:wq` → `chmod +x` → `./nome.sh`;
  nos comandos soltos, a legenda de colar direto no terminal), legenda
  grande em pt-BR, destaque
  do que olhar e fechamento "o que você faz com isso"; controles de pausar,
  repetir, avançar cena e velocidade, tudo dentro do cofre, sem rede e sem
  tocar nos dados (saídas inventadas, sem cliente/host/senha).
- **Como executar:** ao abrir um item, script Bash completo mostra o bloco
  **"Como executar este script"** (`vi nome.sh` → pressione `i`, cole o
  código, `ESC`, `:wq` → `chmod +x nome.sh` → `./nome.sh`, com botões de
  copiar e o mesmo nome `.sh` do vídeo); comando solto mostra só "cole
  direto no terminal e pressione ENTER" (sem `vi`/`chmod`); checklist/texto
  não recebe guia indevido. Vale também para item pessoal novo, pela
  classificação do conteúdo. O assistente responde "como
  executo?", "precisa de chmod?" e "como uso o vi?" direto.
- **Backup:** Ajuda / backup → Exportar (arquivo continua cifrado, abre com a
  mesma senha) e Importar para restaurar ou trocar de aparelho.

## Onde ficam os dados

Hoje, cifrados **neste navegador** (GitHub Pages é estático, sem servidor).
Limpar os dados do navegador apaga o cofre daqui — por isso o backup.

## Nuvem gratuita (opcional, quando quiser sincronizar)

A camada para o Supabase free está pronta em [`supabase/`](supabase/):
`schema.sql` (tabelas + RLS, payload cifrado no cliente) e `GUIA-NUVEM.md`
com o passo a passo. A conta/projeto só o Carlos pode criar; até lá, o
VaultOps **não sincroniza** entre aparelhos — backup exportado/importado é o
caminho. Nunca coloque `service_role` no site; a anon key é pública por
design e quem protege é o RLS + a cifra no cliente.

## Código

`index.html` único e autossuficiente (sem dependências externas), publicado
também em `/vault-ops/` no GitHub Pages. Repo próprio sugerido para o futuro:
`vault-ops`.
