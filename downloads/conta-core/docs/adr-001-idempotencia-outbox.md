# ADR 001 — Idempotência e outbox nas transferências
Transferência é a operação que não pode duplicar nem sumir. Decisões:
- `Idempotency-Key` obrigatória, com constraint única por conta de origem: retry devolve a mesma transferência.
- Débito, crédito, ledger e evento são gravados na mesma transação.
- Evento vai para tabela outbox e é publicado no Kafka depois (at-least-once); consumidor deve ser idempotente.
- Contas travadas com lock pessimista sempre na mesma ordem (por id) para evitar deadlock.
- Valores em centavos inteiros, nunca ponto flutuante.
