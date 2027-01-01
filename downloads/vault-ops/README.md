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
- **Já vem com** os scripts conhecidos: pacote automacoes-totvs (download +
  os 3 scripts), diag-servidor.sh e comandos Linux do dia a dia — edite ou
  apague como quiser. Nenhum dado de cliente no seed.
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
