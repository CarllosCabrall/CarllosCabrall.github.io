# FinCore Lab

Sistema financeiro pessoal fullstack: cadastro e login, contas, categorias,
lançamentos de receita e despesa, transferência entre contas, extrato com
filtros e paginação, e um painel com o resumo do mês.

Construído por [Carlos Cabral](https://github.com/CarllosCabrall) como projeto
de estudo e portfólio, juntando o front-end em React com uma API NestJS e
PostgreSQL. Sugestões e trocas de conhecimento são bem-vindas.

**Página no ar:** https://carlloscabrall.github.io/fincore-lab/
**Acesso inicial:** `carlos@fincore.lab` / `FinCore@2026` (já vem preenchido na
tela de login; também dá para criar uma conta própria).

## O que tem dentro

- **Contas** — corrente, poupança/reserva, carteira, cartão e investimento,
  cada uma com saldo próprio e cor. Conta com histórico é arquivada, não apagada.
- **Categorias** de receita e despesa, criadas automaticamente no cadastro e
  editáveis depois.
- **Lançamentos** — receita/despesa ajusta o saldo da conta na mesma operação;
  editar ou excluir estorna e reaplica o valor, sem saldo quebrado.
- **Transferência entre contas** — débito, crédito e os dois lançamentos do
  extrato acontecem em uma única transação de banco, com **chave de
  idempotência**: clique duplo ou retry de rede com a mesma chave devolve a
  transferência já feita, sem transferir duas vezes. Saldo insuficiente é recusado.
- **Extrato** paginado, com busca por descrição e filtros por conta, categoria e tipo.
- **Painel do mês** — saldo total, receitas, despesas, resultado, gráfico dos
  últimos 6 meses e maiores despesas por categoria. Transferência não conta
  como receita nem despesa.
- **Autenticação** — senha com hash bcrypt, access token JWT de 15 minutos e
  refresh token rotativo guardado como hash no banco (revogado no logout).
- **Papéis** — usuário comum e admin (admin lista usuários e altera papéis).
- **Swagger/OpenAPI** em `/docs` quando a API está rodando.

Todo valor monetário é gravado em **centavos inteiros** — nada de ponto
flutuante em saldo.

## Arquitetura

```
fincore-lab/
├── apps/
│   ├── web/   React 19 + TypeScript + Vite (interface em português, responsiva)
│   └── api/   NestJS 11 + TypeScript + Prisma + PostgreSQL
├── docker-compose.yml   PostgreSQL + API
└── .github/workflows/   CI: build da API, testes e build do front
```

O front tem uma camada de dados com duas implementações do mesmo contrato:

1. **Modo navegador** — roda 100% no navegador, com persistência em
   `localStorage`. É o modo da página pública, porque o GitHub Pages serve
   apenas arquivos estáticos e não executa servidor nem banco de dados.
   A senha é guardada como hash SHA-256 com salt, mas sem servidor isso
   protege só contra leitura casual do armazenamento local — não coloque
   dados reais sensíveis na página pública.
2. **Modo API** — o mesmo front falando com a API NestJS + PostgreSQL
   (JWT + refresh token). Ative compilando com `VITE_API_URL` apontando
   para a API.

## Como rodar completo (API + banco + front)

Pré-requisitos: Node 20+ e Docker.

```bash
# 1. Banco + API (a API aplica as migrations ao subir)
docker compose up -d --build

# 2. Dados iniciais (usuário de acesso + admin)
npm install
DATABASE_URL="postgresql://fincore:fincore_dev_password@localhost:5432/fincore?schema=public" npm run db:seed

# 3. Front apontando para a API
VITE_API_URL=http://localhost:3333 npm run dev:web
```

- Front: http://localhost:5173
- API: http://localhost:3333 — Swagger em http://localhost:3333/docs
- Acesso inicial: `carlos@fincore.lab` / `FinCore@2026`
- Admin: `admin@fincore.lab` / `Admin@2026`

Sem Docker, dá para rodar a API direto: copie `.env.example` para
`apps/api/.env`, ajuste o `DATABASE_URL` do seu PostgreSQL e rode
`npm run db:migrate`, `npm run db:seed` e `npm run dev:api`.

Só o front (modo navegador, igual à página pública): `npm run dev:web`.

## Testes

```bash
npm test
```

13 testes cobrem as regras de dinheiro (efeito no saldo, conversão
reais ↔ centavos, resumo do mês ignorando transferências, validação de
transferência) e o fluxo cadastro → login → contas → lançamentos →
transferência com clique duplo, rotação de refresh token, isolamento entre
usuários e estorno ao editar/excluir. Os testes de fluxo rodam os serviços
contra um Prisma em memória com a mesma semântica de transação; além disso,
o fluxo completo foi exercitado contra PostgreSQL real (migration, seed,
login, transferência idempotente, painel, paginação, admin retornando 403
para usuário comum e Swagger respondendo).

## Decisões e limites honestos

- A página pública roda no navegador porque o GitHub Pages é estático;
  o back-end completo está neste repositório e roda com Docker. Para
  colocar a API no ar de verdade seria preciso uma hospedagem com servidor
  (e trocar `JWT_SECRET` e as senhas de exemplo).
- O saldo de cada conta é mantido junto dos lançamentos, sempre atualizado
  dentro da mesma transação — simples e rápido de ler, com o extrato como
  histórico completo.
- Despesa pode deixar o saldo negativo (pensando em cartão/cheque especial);
  transferência exige saldo suficiente na origem.
- Ainda não tem: recuperação de senha por e-mail, lançamentos recorrentes,
  metas/orçamento por categoria e importação de extrato bancário. São os
  próximos passos naturais.
- As senhas citadas aqui são apenas as contas de exemplo criadas pelo seed
  e pela página pública. Nenhum dado real faz parte do projeto.

## Stack

React · TypeScript · Vite · NestJS · Prisma · PostgreSQL · JWT · bcrypt ·
Zod · Swagger/OpenAPI · Vitest · Docker Compose · GitHub Actions
