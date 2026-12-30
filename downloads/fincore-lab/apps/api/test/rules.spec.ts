import { describe, expect, it } from 'vitest';
import {
  balanceEffectCents,
  formatCentsBRL,
  parseMoneyToCents,
  summarizeMonth,
  validateTransfer,
} from '../src/domain/rules';

describe('regras de dinheiro', () => {
  it('receita e transferência recebida somam; despesa e transferência enviada subtraem', () => {
    expect(balanceEffectCents('INCOME', 1500)).toBe(1500);
    expect(balanceEffectCents('TRANSFER_IN', 1500)).toBe(1500);
    expect(balanceEffectCents('EXPENSE', 1500)).toBe(-1500);
    expect(balanceEffectCents('TRANSFER_OUT', 1500)).toBe(-1500);
  });

  it('rejeita valor zero, negativo ou fracionário em centavos', () => {
    expect(() => balanceEffectCents('INCOME', 0)).toThrow();
    expect(() => balanceEffectCents('EXPENSE', -100)).toThrow();
    expect(() => balanceEffectCents('INCOME', 10.5)).toThrow();
  });

  it('converte texto em reais para centavos sem erro de ponto flutuante', () => {
    expect(parseMoneyToCents('1.234,56')).toBe(123456);
    expect(parseMoneyToCents('R$ 89,90')).toBe(8990);
    expect(parseMoneyToCents('1234.56')).toBe(123456);
    expect(parseMoneyToCents('0,10') + parseMoneyToCents('0,20')).toBe(30);
  });

  it('formata centavos em BRL', () => {
    expect(formatCentsBRL(123456)).toContain('1.234,56');
  });

  it('resumo do mês ignora transferências', () => {
    const summary = summarizeMonth([
      { type: 'INCOME', amountCents: 500000 },
      { type: 'EXPENSE', amountCents: 175000 },
      { type: 'TRANSFER_OUT', amountCents: 80000 },
      { type: 'TRANSFER_IN', amountCents: 80000 },
    ]);
    expect(summary).toEqual({ incomeCents: 500000, expenseCents: 175000, netCents: 325000 });
  });
});

describe('validação de transferência', () => {
  const base = { fromAccountId: 'a', toAccountId: 'b', amountCents: 10000, fromBalanceCents: 50000 };

  it('aceita transferência válida', () => {
    expect(validateTransfer(base)).toEqual({ ok: true });
  });

  it('rejeita mesma conta na origem e no destino', () => {
    expect(validateTransfer({ ...base, toAccountId: 'a' }).ok).toBe(false);
  });

  it('rejeita valor maior que o saldo', () => {
    const result = validateTransfer({ ...base, amountCents: 50001 });
    expect(result.ok).toBe(false);
    expect(result.reason).toContain('insuficiente');
  });

  it('aceita transferir exatamente o saldo inteiro', () => {
    expect(validateTransfer({ ...base, amountCents: 50000 }).ok).toBe(true);
  });
});
