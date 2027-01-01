# VaultOps na nuvem (Supabase grátis) — o passo que só você faz

Carlos, hoje o VaultOps guarda tudo **neste navegador**, cifrado com a sua senha.
Isso já funciona. A nuvem serve para você abrir o mesmo cofre em outro aparelho
(celular, outro PC). Para ligar, falta um passo que **só você pode fazer**:
criar a conta gratuita no Supabase — conta e senha são suas, ninguém cria por você.

> **Honestidade primeiro:** fazer os passos abaixo prepara o banco na nuvem,
> mas o app **ainda não sincroniza sozinho** nesta versão. Depois que você
> criar o projeto e me passar a URL + a chave pública (passo 4), eu ligo a
> sincronização no app e a gente testa junto. Nada aqui apaga ou move o cofre
> que já está no seu navegador.

Tempo estimado: uns 10 minutos. Custo: R$ 0 (plano free).

## Antes de começar

- Faça um **backup do cofre** no app (exportar) e guarde o arquivo. É o seu
  seguro para qualquer imprevisto, com ou sem nuvem.
- Você vai lidar com **três senhas diferentes**, não confunda:
  1. **Senha do cofre** (a do VaultOps) — nunca sai do seu aparelho, nunca
     digite ela no Supabase.
  2. **Senha da conta Supabase** — para entrar no site supabase.com.
  3. **Senha do banco de dados** — criada ao criar o projeto (passo 2);
     guarde num lugar seguro, ela não é usada no dia a dia.

## Passo 1 — Criar a conta

1. Acesse **supabase.com** e clique em **Start your project** (ou **Sign in**).
2. Crie a conta com seu e-mail (ou entre com o GitHub, se preferir).
3. Confirme o e-mail se ele pedir.

## Passo 2 — Criar o projeto

1. Clique em **New project**.
2. Nome: `vaultops` (ou o que você quiser).
3. **Database password**: gere uma senha forte e **salve ela** (gerenciador de
   senhas ou anotação segura). Não use a senha do cofre aqui.
4. Região: se aparecer **South America (São Paulo)**, escolha ela (mais perto,
   mais rápido). Se não aparecer, qualquer uma serve.
5. Plano: **Free**. Clique em **Create new project** e espere ele preparar
   (leva 1–2 minutos).

## Passo 3 — Rodar o SQL pronto

1. No menu lateral do projeto, abra **SQL Editor**.
2. Clique em **New query**.
3. Abra o arquivo **`schema.sql`** que está junto deste guia, copie **tudo** e
   cole no editor.
4. Clique em **Run**. Deve aparecer uma mensagem de sucesso, sem erro vermelho.
5. Conferência rápida: no menu **Table Editor** devem existir as tabelas
   `cofre_config` e `cofre_itens`, vazias. É isso mesmo — seus scripts ainda
   não subiram; isso acontece quando a sincronização for ligada no app.

Esse SQL cria as tabelas já com a trava de segurança ligada (RLS: cada usuário
só enxerga as próprias linhas) e preparado para receber os itens **já cifrados**
pelo app — o servidor nunca vê seus scripts em claro.

## Passo 4 — Pegar a URL e a chave pública

1. No projeto, abra **Project Settings** (engrenagem) → **API**
   (em versões novas do painel pode estar em **Settings → API Keys**).
2. Copie dois valores:
   - **Project URL** — algo como `https://abcdefgh.supabase.co`
   - **anon public** key — uma chave longa que começa com `eyJ...`
3. **Onde colar:** no app, na tela de configurações da nuvem, nos campos
   **URL do Supabase** e **Chave pública (anon)** — ou, se a tela ainda não
   existir na sua versão, é só me mandar esses dois valores aqui no chat que
   eu coloco na configuração do app (`SUPABASE_URL` e `SUPABASE_ANON_KEY`) e
   ligo a sincronização para a gente testar.

## Avisos de segurança (importantes)

- **A chave `anon` é pública por design.** Ela pode aparecer no site e no
  GitHub sem problema: sozinha ela não abre nada, porque a trava RLS só deixa
  cada usuário logado ver as próprias linhas — e, mesmo assim, os itens sobem
  cifrados com a senha do seu cofre.
- **A chave `service_role` é o oposto: é secreta e passa por cima de todas as
  travas.** Ela **nunca** vai no site, no GitHub nem no chat. Se um dia ela
  vazar, troque no painel imediatamente. Para o VaultOps, ela nem é necessária.
- **A senha do cofre não vai para a nuvem.** Nem no cadastro, nem na
  sincronização. Se algum site pedir a senha do cofre fora do próprio app,
  desconfie.
- **Plano free pode pausar o projeto** depois de um tempo sem uso. Se um dia a
  sincronização parar, entre no painel do Supabase e reative o projeto com um
  clique — os dados continuam lá, e o cofre local segue funcionando offline.
- **Backup continua obrigatório.** Nuvem não substitui backup: se você esquecer
  a senha do cofre, nem o Supabase consegue abrir os itens cifrados.

## Resumo do que você me entrega

Depois dos passos 1–4, me mande só isto:

```
URL do Supabase: https://....supabase.co
Chave anon: eyJ....
```

Aí eu ligo a sincronização no app, a gente testa salvando um script e abrindo
em outro navegador, e só então ela passa a valer de verdade.
