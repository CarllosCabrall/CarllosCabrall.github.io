/**
 * Regras puras de dinheiro do FinCore Lab.
 * Todo valor monetário trafega e é gravado em centavos (inteiro),
 * para nunca depender de ponto flutuante em saldo.
 */

export type TransactionKind = 'INCOME' | 'EXPENSE' | 'TRANSFER_IN' | 'TRANSFER_OUT';

/** Efeito de um lançamento no saldo da conta, em centavos. */
export function balanceEffectCents(type: TransactionKind, amountCents: number): number {
  if (!Number.isInteger(amountCents) || amountCents <= 0) {
    throw new Error('O valor deve ser um inteiro positivo em centavos.');
  }
  return type === 'INCOME' || type === 'TRANSFER_IN' ? amountCents : -amountCents;
}

export interface TransferCheck {
  ok: boolean;
  reason?: string;
}

/** Valida as regras de uma transferência entre contas do mesmo usuário. */
export function validateTransfer(input: {
  fromAccountId: string;
  toAccountId: string;
  amountCents: number;
  fromBalanceCents: number;
}): TransferCheck {
  if (input.fromAccountId === input.toAccountId) {
    return { ok: false, reason: 'A conta de origem e a de destino devem ser diferentes.' };
  }
  if (!Number.isInteger(input.amountCents) || input.amountCents <= 0) {
    return { ok: false, reason: 'O valor da transferência deve ser maior que zero.' };
  }
  if (input.amountCents > input.fromBalanceCents) {
    return { ok: false, reason: 'Saldo insuficiente na conta de origem.' };
  }
  return { ok: true };
}

/** Converte "1.234,56" ou "1234.56" para centavos inteiros. */
export function parseMoneyToCents(value: string): number {
  const clean = value.trim().replace(/[R$\s]/g, '');
  if (!clean) throw new Error('Valor vazio.');
  const normalized = clean.includes(',')
    ? clean.replace(/\./g, '').replace(',', '.')
    : clean;
  const parsed = Number(normalized);
  if (!Number.isFinite(parsed)) throw new Error(`Valor inválido: ${value}`);
  return Math.round(parsed * 100);
}

export function formatCentsBRL(cents: number): string {
  return (cents / 100).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
}

/** Resumo do mês a partir dos lançamentos (transferências não são receita nem despesa). */
export function summarizeMonth(
  transactions: Array<{ type: TransactionKind; amountCents: number }>,
): { incomeCents: number; expenseCents: number; netCents: number } {
  let incomeCents = 0;
  let expenseCents = 0;
  for (const tx of transactions) {
    if (tx.type === 'INCOME') incomeCents += tx.amountCents;
    if (tx.type === 'EXPENSE') expenseCents += tx.amountCents;
  }
  return { incomeCents, expenseCents, netCents: incomeCents - expenseCents };
}
