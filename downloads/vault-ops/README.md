# VaultOps — Cofre de Scripts

Cofre pessoal de scripts, comandos e passo a passos do Carlos, com cara de DevOps:
futurista, fumaça animada no site inteiro e feito para colar e salvar em segundos.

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
- **Já vem com 98 scripts**: pacote automacoes-totvs (download + os 3
  scripts), diag-servidor.sh, comandos Linux do dia a dia (log, disco,
  Java pesado, porta ocupada, certificado, backup…), scripts básicos
  (variáveis, if/else, loops, função, menu) e o acervo do dia a dia Fluig:
  coleta para ticket, usuários/licenças, atualização e reinício do Fluig,
  réplica produção → dev, sync bucket/rsync, acesso à base, diagnóstico de
  integração, gerador de pedidos — mais 12 checklists de procedimento,
  8 automações orquestradas estilo PIMS e 18 scripts avulsos por etapa
  (procedimento → automação → etapas). Descrições resumidas em todos
  ("o que faz + use quando…"). Edite ou apague como quiser; nenhum dado de
  cliente no seed (só placeholders). Cofre já criado recebe os scripts
  novos uma única vez ao desbloquear, sem duplicar, sem ressuscitar
  excluídos e sem sobrescrever edição sua.
- **Atalhos por situação:** "O que está acontecendo?" — cliente reclamou
  de lentidão, disco cheio, erro no log, serviço caiu, certificado
  vencendo, site não responde (e mais situações) abrem direto o script
  certo ou o assistente com a ordem de investigação; favoritos e recentes
  logo abaixo. Teclado: `/` busca, `N` novo script, `Esc` limpa.
- **Busca por descrição:** escreva do seu jeito ("ver log", "disco cheio",
  "atualizar fluig", "usuários ativos", "pedir backup") e o script certo
  sobe no topo, com sugestões enquanto digita.
- **Assistente local:** orbe no canto — pergunte "qual script me ajudaria?"
  descrevendo o problema e ele indica scripts do próprio cofre, na ordem
  de usar. É inteligência local (regras + sinônimos + ranking), offline,
  nada sai do aparelho; não é um LLM na nuvem.
- **Cofre vivo:** após o login, fumaça mais presente, terminal digitando
  comandos do acervo, cards em cascata e contadores animados (respeita
  movimento reduzido e celular).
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
