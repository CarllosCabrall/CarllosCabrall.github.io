import {
  BadRequestException,
  ConflictException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { balanceEffectCents, summarizeMonth, validateTransfer } from '../domain/rules';
import { PrismaService } from '../prisma/prisma.service';

export interface AccountInput {
  name: string;
  type: 'CHECKING' | 'SAVINGS' | 'CASH' | 'CREDIT_CARD' | 'INVESTMENT';
  color?: string;
  initialBalanceCents?: number;
}

export interface TransactionInput {
  accountId: string;
  categoryId?: string | null;
  type: 'INCOME' | 'EXPENSE';
  amountCents: number;
  description: string;
  date: string;
}

export interface TransactionFilters {
  accountId?: string;
  categoryId?: string;
  type?: string;
  search?: string;
  from?: string;
  to?: string;
}

@Injectable()
export class FinanceService {
  constructor(private readonly prisma: PrismaService) {}

  // ---------- Contas ----------
  listAccounts(userId: string) {
    return this.prisma.account.findMany({
      where: { userId, archived: false },
      orderBy: { createdAt: 'asc' },
    });
  }

  async createAccount(userId: string, input: AccountInput) {
    const initial = input.initialBalanceCents ?? 0;
    return this.prisma.$transaction(async (tx) => {
      const account = await tx.account.create({
        data: {
          userId,
          name: input.name.trim(),
          type: input.type,
          color: input.color ?? '#0e7c5b',
          balanceCents: initial,
        },
      });
      if (initial !== 0) {
        await tx.transaction.create({
          data: {
            userId,
            accountId: account.id,
            type: initial > 0 ? 'INCOME' : 'EXPENSE',
            amountCents: Math.abs(initial),
            description: 'Saldo inicial',
            date: new Date(),
          },
        });
      }
      return account;
    });
  }

  async updateAccount(userId: string, id: string, input: Partial<AccountInput>) {
    await this.ownedAccount(userId, id);
    return this.prisma.account.update({
      where: { id },
      data: {
        ...(input.name !== undefined ? { name: input.name.trim() } : {}),
        ...(input.type !== undefined ? { type: input.type } : {}),
        ...(input.color !== undefined ? { color: input.color } : {}),
      },
    });
  }

  async deleteAccount(userId: string, id: string) {
    const account = await this.ownedAccount(userId, id);
    const count = await this.prisma.transaction.count({ where: { accountId: id } });
    if (count > 0 || account.balanceCents !== 0) {
      // Conta com histórico é arquivada, nunca apagada com lançamentos dentro.
      await this.prisma.account.update({ where: { id }, data: { archived: true } });
      return { ok: true, archived: true };
    }
    await this.prisma.account.delete({ where: { id } });
    return { ok: true, archived: false };
  }

  private async ownedAccount(userId: string, id: string) {
    const account = await this.prisma.account.findFirst({ where: { id, userId } });
    if (!account) throw new NotFoundException('Conta não encontrada.');
    return account;
  }

  // ---------- Categorias ----------
  listCategories(userId: string) {
    return this.prisma.category.findMany({
      where: { userId },
      orderBy: [{ kind: 'asc' }, { name: 'asc' }],
    });
  }

  async createCategory(
    userId: string,
    input: { name: string; kind: 'INCOME' | 'EXPENSE'; color?: string; icon?: string },
  ) {
    try {
      return await this.prisma.category.create({
        data: {
          userId,
          name: input.name.trim(),
          kind: input.kind,
          color: input.color ?? '#64748b',
          icon: input.icon ?? 'tag',
        },
      });
    } catch (error: any) {
      if (error?.code === 'P2002') {
        throw new ConflictException('Já existe uma categoria com este nome neste tipo.');
      }
      throw error;
    }
  }

  async updateCategory(
    userId: string,
    id: string,
    input: { name?: string; color?: string; icon?: string },
  ) {
    const category = await this.prisma.category.findFirst({ where: { id, userId } });
    if (!category) throw new NotFoundException('Categoria não encontrada.');
    return this.prisma.category.update({
      where: { id },
      data: {
        ...(input.name !== undefined ? { name: input.name.trim() } : {}),
        ...(input.color !== undefined ? { color: input.color } : {}),
        ...(input.icon !== undefined ? { icon: input.icon } : {}),
      },
    });
  }

  async deleteCategory(userId: string, id: string) {
    const category = await this.prisma.category.findFirst({ where: { id, userId } });
    if (!category) throw new NotFoundException('Categoria não encontrada.');
    await this.prisma.category.delete({ where: { id } });
    return { ok: true };
  }

  // ---------- Transações ----------
  async listTransactions(
    userId: string,
    filters: TransactionFilters,
    page: { page: number; pageSize: number; skip: number; take: number },
  ) {
    const where: any = { userId };
    if (filters.accountId) where.accountId = filters.accountId;
    if (filters.categoryId) where.categoryId = filters.categoryId;
    if (filters.type) where.type = filters.type;
    if (filters.search) {
      where.description = { contains: filters.search, mode: 'insensitive' };
    }
    if (filters.from || filters.to) {
      where.date = {};
      if (filters.from) where.date.gte = new Date(filters.from);
      if (filters.to) where.date.lte = new Date(filters.to);
    }
    const [items, total] = await Promise.all([
      this.prisma.transaction.findMany({
        where,
        include: {
          account: { select: { id: true, name: true, color: true } },
          category: { select: { id: true, name: true, color: true, icon: true } },
        },
        orderBy: [{ date: 'desc' }, { createdAt: 'desc' }],
        skip: page.skip,
        take: page.take,
      }),
      this.prisma.transaction.count({ where }),
    ]);
    return { items, total, page: page.page, pageSize: page.pageSize, totalPages: Math.max(1, Math.ceil(total / page.pageSize)) };
  }

  async createTransaction(userId: string, input: TransactionInput) {
    await this.ownedAccount(userId, input.accountId);
    if (input.categoryId) {
      const category = await this.prisma.category.findFirst({
        where: { id: input.categoryId, userId },
      });
      if (!category) throw new NotFoundException('Categoria não encontrada.');
      if (category.kind !== input.type) {
        throw new BadRequestException('A categoria não combina com o tipo do lançamento.');
      }
    }
    return this.prisma.$transaction(async (tx) => {
      const transaction = await tx.transaction.create({
        data: {
          userId,
          accountId: input.accountId,
          categoryId: input.categoryId ?? null,
          type: input.type,
          amountCents: input.amountCents,
          description: input.description.trim(),
          date: new Date(input.date),
        },
      });
      await tx.account.update({
        where: { id: input.accountId },
        data: { balanceCents: { increment: balanceEffectCents(input.type, input.amountCents) } },
      });
      return transaction;
    });
  }

  async updateTransaction(userId: string, id: string, input: Partial<TransactionInput>) {
    const current = await this.prisma.transaction.findFirst({ where: { id, userId } });
    if (!current) throw new NotFoundException('Lançamento não encontrado.');
    if (current.transferId) {
      throw new BadRequestException('Lançamentos de transferência não são editáveis; exclua a transferência.');
    }
    const next: TransactionInput = {
      accountId: input.accountId ?? current.accountId,
      categoryId: input.categoryId !== undefined ? input.categoryId : current.categoryId,
      type: input.type ?? (current.type as 'INCOME' | 'EXPENSE'),
      amountCents: input.amountCents ?? current.amountCents,
      description: input.description ?? current.description,
      date: input.date ?? current.date.toISOString(),
    };
    await this.ownedAccount(userId, next.accountId);
    return this.prisma.$transaction(async (tx) => {
      // Estorna o efeito antigo e aplica o novo, na mesma transação.
      await tx.account.update({
        where: { id: current.accountId },
        data: { balanceCents: { increment: -balanceEffectCents(current.type, current.amountCents) } },
      });
      const updated = await tx.transaction.update({
        where: { id },
        data: {
          accountId: next.accountId,
          categoryId: next.categoryId ?? null,
          type: next.type,
          amountCents: next.amountCents,
          description: next.description.trim(),
          date: new Date(next.date),
        },
      });
      await tx.account.update({
        where: { id: next.accountId },
        data: { balanceCents: { increment: balanceEffectCents(next.type, next.amountCents) } },
      });
      return updated;
    });
  }

  async deleteTransaction(userId: string, id: string) {
    const current = await this.prisma.transaction.findFirst({ where: { id, userId } });
    if (!current) throw new NotFoundException('Lançamento não encontrado.');
    if (current.transferId) {
      return this.deleteTransfer(userId, current.transferId);
    }
    await this.prisma.$transaction(async (tx) => {
      await tx.account.update({
        where: { id: current.accountId },
        data: { balanceCents: { increment: -balanceEffectCents(current.type, current.amountCents) } },
      });
      await tx.transaction.delete({ where: { id } });
    });
    return { ok: true };
  }

  // ---------- Transferências ----------
  /**
   * Transferência entre contas em uma única transação de banco:
   * debita a origem, credita o destino e grava os dois lançamentos.
   * A chave de idempotência garante que clique duplo ou retry de rede
   * com a mesma chave devolve a transferência já feita, sem repetir.
   */
  async createTransfer(
    userId: string,
    input: {
      fromAccountId: string;
      toAccountId: string;
      amountCents: number;
      description?: string;
      date: string;
      idempotencyKey: string;
    },
  ) {
    const existing = await this.prisma.transfer.findFirst({
      where: { userId, idempotencyKey: input.idempotencyKey },
    });
    if (existing) return { transfer: existing, duplicated: true };

    try {
      const transfer = await this.prisma.$transaction(async (tx) => {
        const from = await tx.account.findFirst({ where: { id: input.fromAccountId, userId } });
        const to = await tx.account.findFirst({ where: { id: input.toAccountId, userId } });
        if (!from) throw new NotFoundException('Conta de origem não encontrada.');
        if (!to) throw new NotFoundException('Conta de destino não encontrada.');

        const check = validateTransfer({
          fromAccountId: input.fromAccountId,
          toAccountId: input.toAccountId,
          amountCents: input.amountCents,
          fromBalanceCents: from.balanceCents,
        });
        if (!check.ok) throw new BadRequestException(check.reason);

        const description = input.description?.trim() || 'Transferência entre contas';
        const date = new Date(input.date);
        const created = await tx.transfer.create({
          data: {
            userId,
            fromAccountId: input.fromAccountId,
            toAccountId: input.toAccountId,
            amountCents: input.amountCents,
            description,
            date,
            idempotencyKey: input.idempotencyKey,
          },
        });
        await tx.account.update({
          where: { id: from.id },
          data: { balanceCents: { increment: -input.amountCents } },
        });
        await tx.account.update({
          where: { id: to.id },
          data: { balanceCents: { increment: input.amountCents } },
        });
        await tx.transaction.createMany({
          data: [
            {
              userId,
              accountId: from.id,
              transferId: created.id,
              type: 'TRANSFER_OUT',
              amountCents: input.amountCents,
              description: `${description} → ${to.name}`,
              date,
            },
            {
              userId,
              accountId: to.id,
              transferId: created.id,
              type: 'TRANSFER_IN',
              amountCents: input.amountCents,
              description: `${description} ← ${from.name}`,
              date,
            },
          ],
        });
        return created;
      });
      return { transfer, duplicated: false };
    } catch (error: any) {
      // Corrida entre duas requisições com a mesma chave: a constraint única
      // barra a segunda e devolvemos a transferência vencedora.
      if (error?.code === 'P2002') {
        const winner = await this.prisma.transfer.findFirst({
          where: { userId, idempotencyKey: input.idempotencyKey },
        });
        if (winner) return { transfer: winner, duplicated: true };
      }
      throw error;
    }
  }

  listTransfers(userId: string, page: { skip: number; take: number }) {
    return this.prisma.transfer.findMany({
      where: { userId },
      include: {
        fromAccount: { select: { id: true, name: true } },
        toAccount: { select: { id: true, name: true } },
      },
      orderBy: [{ date: 'desc' }, { createdAt: 'desc' }],
      skip: page.skip,
      take: page.take,
    });
  }

  async deleteTransfer(userId: string, id: string) {
    const transfer = await this.prisma.transfer.findFirst({ where: { id, userId } });
    if (!transfer) throw new NotFoundException('Transferência não encontrada.');
    await this.prisma.$transaction(async (tx) => {
      await tx.account.update({
        where: { id: transfer.fromAccountId },
        data: { balanceCents: { increment: transfer.amountCents } },
      });
      await tx.account.update({
        where: { id: transfer.toAccountId },
        data: { balanceCents: { increment: -transfer.amountCents } },
      });
      await tx.transfer.delete({ where: { id } }); // lançamentos caem por cascade
    });
    return { ok: true };
  }

  // ---------- Dashboard ----------
  async dashboard(userId: string, month?: string) {
    const reference = month ? new Date(`${month}-01T00:00:00`) : new Date();
    const start = new Date(reference.getFullYear(), reference.getMonth(), 1);
    const end = new Date(reference.getFullYear(), reference.getMonth() + 1, 1);

    const [accounts, monthTransactions, recent, expenseByCategory] = await Promise.all([
      this.listAccounts(userId),
      this.prisma.transaction.findMany({
        where: { userId, date: { gte: start, lt: end } },
        select: { type: true, amountCents: true, date: true },
      }),
      this.prisma.transaction.findMany({
        where: { userId },
        include: {
          account: { select: { id: true, name: true, color: true } },
          category: { select: { id: true, name: true, color: true, icon: true } },
        },
        orderBy: [{ date: 'desc' }, { createdAt: 'desc' }],
        take: 8,
      }),
      this.prisma.transaction.groupBy({
        by: ['categoryId'],
        where: { userId, type: 'EXPENSE', date: { gte: start, lt: end } },
        _sum: { amountCents: true },
        orderBy: { _sum: { amountCents: 'desc' } },
        take: 6,
      }),
    ]);

    const categoryIds = expenseByCategory
      .map((row) => row.categoryId)
      .filter((id): id is string => Boolean(id));
    const categories = categoryIds.length
      ? await this.prisma.category.findMany({ where: { id: { in: categoryIds } } })
      : [];
    const categoryById = new Map(categories.map((c) => [c.id, c]));

    // Série dos últimos 6 meses para o gráfico de receitas x despesas.
    const seriesStart = new Date(reference.getFullYear(), reference.getMonth() - 5, 1);
    const seriesTransactions = await this.prisma.transaction.findMany({
      where: { userId, date: { gte: seriesStart, lt: end }, type: { in: ['INCOME', 'EXPENSE'] } },
      select: { type: true, amountCents: true, date: true },
    });
    const series = Array.from({ length: 6 }, (_, index) => {
      const date = new Date(reference.getFullYear(), reference.getMonth() - 5 + index, 1);
      const inMonth = seriesTransactions.filter(
        (tx) => tx.date.getFullYear() === date.getFullYear() && tx.date.getMonth() === date.getMonth(),
      );
      const summary = summarizeMonth(inMonth);
      return {
        month: `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}`,
        label: date.toLocaleDateString('pt-BR', { month: 'short' }).replace('.', ''),
        incomeCents: summary.incomeCents,
        expenseCents: summary.expenseCents,
      };
    });

    const summary = summarizeMonth(monthTransactions);
    return {
      month: `${start.getFullYear()}-${String(start.getMonth() + 1).padStart(2, '0')}`,
      totalBalanceCents: accounts.reduce((sum, account) => sum + account.balanceCents, 0),
      incomeCents: summary.incomeCents,
      expenseCents: summary.expenseCents,
      netCents: summary.netCents,
      accounts,
      recentTransactions: recent,
      expensesByCategory: expenseByCategory.map((row) => ({
        category: row.categoryId ? categoryById.get(row.categoryId) ?? null : null,
        totalCents: row._sum.amountCents ?? 0,
      })),
      series,
    };
  }
}
