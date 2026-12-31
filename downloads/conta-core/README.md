# ContaCore

API de contas e transferências instantâneas construída com **Java 21 e Spring Boot 3**, estudando o que bancos e fintechs pedem no dia a dia: transferência que não duplica, saldo que não fica negativo e evento que não se perde.

## O que tem aqui

- Cadastro e login com **Spring Security + JWT** curto e senha com BCrypt
- Conta criada automaticamente no cadastro, depósito e saldo em **centavos inteiros**
- Transferência atômica entre contas com **`Idempotency-Key`** obrigatória: repetir a chamada devolve a mesma transferência, sem debitar duas vezes
- **Ledger** de débito/crédito com saldo após cada lançamento e extrato paginado
- **Outbox transacional**: evento `transfer.completed` gravado na mesma transação e publicado no **Kafka**
- Lock pessimista nas duas contas, sempre na mesma ordem, para evitar deadlock e saldo negativo sob concorrência
- **PostgreSQL** no Docker Compose, H2 para rodar local sem instalar nada
- Actuator + métricas **Prometheus**, documentação **OpenAPI/Swagger**
- Testes de integração com JUnit e MockMvc cobrindo fluxo completo, idempotência, saldo insuficiente e acesso sem token
- CI no GitHub Actions e Dockerfile

## Como rodar

Local, sem Docker (banco H2 em memória):

```bash
mvn spring-boot:run
```

Completo, com PostgreSQL e Kafka:

```bash
mvn package -DskipTests
docker compose up --build
```

Swagger em `http://localhost:8080/swagger-ui.html`.

## Exemplo de transferência

```bash
curl -X POST localhost:8080/api/transfers \
  -H "Authorization: Bearer <token>" \
  -H "Idempotency-Key: pedido-123" \
  -H "Content-Type: application/json" \
  -d '{"fromAccountId":"<uuid>","toAccountNumber":"123456-7","amountCents":25000}'
```

## Decisões e limites

As decisões principais estão em `docs/adr-001-idempotencia-outbox.md`. Limites honestos: não é integração Pix real nem sistema bancário de produção; não tem refresh token, recuperação de senha, limites/antifraude nem testes de carga. É um projeto de estudo e portfólio, feito para praticar a stack e os problemas certos.

---

# ContaCore (EN)

Instant-transfer accounts API built with **Java 21 and Spring Boot 3**: JWT auth with BCrypt, atomic transfers with mandatory idempotency keys, debit/credit ledger, paginated statements, transactional outbox publishing to Kafka, PostgreSQL via Docker Compose, Prometheus metrics, OpenAPI docs, integration tests and GitHub Actions CI. Amounts are integer cents. It is a study/portfolio project — no real Pix integration and no production banking claims.
