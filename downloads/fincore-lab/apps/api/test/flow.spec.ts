import { beforeEach, describe, expect, it } from 'vitest';
import { AuthService } from '../src/auth/auth.service';
import { FinanceService } from '../src/finance/finance.service';
import { FakePrisma } from './fake-prisma';

/**
 * Fluxo de ponta a ponta dos serviços (sem HTTP e sem banco real):
 * cadastro → login → contas → lançamentos → transferência → extrato/dashboard.
 * A mesma lógica roda contra o PostgreSQL via Prisma em produção local.
 */
describe('fluxo cadastro → login → transferência', () => {
  let prisma: FakePrisma;
  let auth: AuthService;
  let finance: FinanceService;

  beforeEach(() => {
    prisma = new FakePrisma();
    auth = new AuthService(prisma as any);
    finance = new FinanceService(prisma as any);
  });

  it('cadastra, loga, movimenta e transfere sem duplicar no clique duplo', async () => {
    const registered = await auth.register('Carlos Cabral', 'carlos@fincore.lab', 'FinCore@2026');
    expect(registered.accessToken).toBeTruthy();
    expect(registered.refreshToken).toBeTruthy();
    // Senha nunca fica em texto puro.
    expect(prisma.user.rows[0].passwordHash).not.toContain('FinCore@2026');
    // Categorias iniciais criadas no cadastro.
    expect(prisma.category.rows.length).toBeGreaterThanOrEqual(7);

    await expect(auth.login('carlos@fincore.lab', 'senha-errada')).rejects.toThrow();
    const logged = await auth.login('carlos@fincore.lab', 'FinCore@2026');
    const userId = logged.user.id;
    expect(auth.verifyAccessToken(logged.accessToken).id).toBe(userId);

    const checking = await finance.createAccount(userId, {
      name: 'Conta corrente',
      type: 'CHECKING',
      initialBalanceCents: 300000,
    });
    const savings = await finance.createAccount(userId, { name: 'Reserva', type: 'SAVINGS' });
    expect(checking.balanceCents).toBe(300000);

    const categories = await finance.listCategories(userId);
    const moradia = categories.find((c: any) => c.name === 'Moradia');
    await finance.createTransaction(userId, {
      accountId: checking.id,
      categoryId: moradia.id,
      type: 'EXPENSE',
      amountCents: 175000,
      description: 'Moradia e condomínio',
      date: new Date().toISOString(),
    });
    let accounts = await finance.listAccounts(userId);
    expect(accounts.find((a: any) => a.id === checking.id)?.balanceCents).toBe(125000);

    const payload = {
      fromAccountId: checking.id,
      toAccountId: savings.id,
      amountCents: 50000,
      description: 'Guardar na reserva',
      date: new Date().toISOString(),
      idempotencyKey: 'clique-duplo-0001',
    };
    const first = await finance.createTransfer(userId, payload);
    const second = await finance.createTransfer(userId, payload); // clique duplo / retry
    expect(first.duplicated).toBe(false);
    expect(second.duplicated).toBe(true);
    expect(second.transfer.id).toBe(first.transfer.id);

    accounts = await finance.listAccounts(userId);
    expect(accounts.find((a: any) => a.id === checking.id)?.balanceCents).toBe(75000);
    expect(accounts.find((a: any) => a.id === savings.id)?.balanceCents).toBe(50000);

    const statement = await finance.listTransactions(userId, {}, { page: 1, pageSize: 20, skip: 0, take: 20 });
    const transferEntries = statement.items.filter((tx: any) => tx.transferId === first.transfer.id);
    expect(transferEntries).toHaveLength(2);

    // Saldo insuficiente não transfere e não altera nada.
    await expect(
      finance.createTransfer(userId, { ...payload, amountCents: 999999, idempotencyKey: 'sem-saldo-0001' }),
    ).rejects.toThrow('insuficiente');
    accounts = await finance.listAccounts(userId);
    expect(accounts.find((a: any) => a.id === checking.id)?.balanceCents).toBe(75000);

    // Excluir a transferência estorna os dois lados.
    await finance.deleteTransfer(userId, first.transfer.id);
    accounts = await finance.listAccounts(userId);
    expect(accounts.find((a: any) => a.id === checking.id)?.balanceCents).toBe(125000);
    expect(accounts.find((a: any) => a.id === savings.id)?.balanceCents).toBe(0);
  });

  it('refresh token rotaciona e o antigo deixa de valer', async () => {
    const registered = await auth.register('Ana', 'ana@fincore.lab', 'SenhaForte@1');
    const renewed = await auth.refresh(registered.refreshToken);
    expect(renewed.refreshToken).not.toBe(registered.refreshToken);
    await expect(auth.refresh(registered.refreshToken)).rejects.toThrow();
    await auth.logout(renewed.refreshToken);
    await expect(auth.refresh(renewed.refreshToken)).rejects.toThrow();
  });

  it('não deixa um usuário mexer nas contas de outro', async () => {
    const ana = await auth.register('Ana', 'ana@fincore.lab', 'SenhaForte@1');
    const bruno = await auth.register('Bruno', 'bruno@fincore.lab', 'SenhaForte@1');
    const account = await finance.createAccount(ana.user.id, {
      name: 'Conta da Ana',
      type: 'CHECKING',
      initialBalanceCents: 10000,
    });
    await expect(
      finance.createTransaction(bruno.user.id, {
        accountId: account.id,
        type: 'EXPENSE',
        amountCents: 5000,
        description: 'Tentativa indevida',
        date: new Date().toISOString(),
      }),
    ).rejects.toThrow('não encontrada');
  });

  it('editar e excluir lançamento estorna o saldo corretamente', async () => {
    const { user } = await auth.register('Carlos', 'c@fincore.lab', 'FinCore@2026');
    const account = await finance.createAccount(user.id, {
      name: 'Conta corrente',
      type: 'CHECKING',
      initialBalanceCents: 100000,
    });
    const tx = await finance.createTransaction(user.id, {
      accountId: account.id,
      type: 'EXPENSE',
      amountCents: 20000,
      description: 'Mercado',
      date: new Date().toISOString(),
    });
    await finance.updateTransaction(user.id, tx.id, { amountCents: 25000 });
    let accounts = await finance.listAccounts(user.id);
    expect(accounts[0].balanceCents).toBe(75000);
    await finance.deleteTransaction(user.id, tx.id);
    accounts = await finance.listAccounts(user.id);
    expect(accounts[0].balanceCents).toBe(100000);
  });
});
