import { PrismaClient } from '@prisma/client';
import * as bcrypt from 'bcryptjs';

/**
 * Seed de desenvolvimento: cria o usuário de acesso inicial e um admin,
 * com contas, categorias e lançamentos de exemplo para explorar o sistema.
 * Rode com: npm run db:seed (na raiz) depois das migrations.
 */
const prisma = new PrismaClient();

async function main(): Promise<void> {
  const email = 'carlos@fincore.lab';
  const existing = await prisma.user.findUnique({ where: { email } });
  if (existing) {
    console.log('Seed já aplicado para', email);
    return;
  }

  const user = await prisma.user.create({
    data: {
      name: 'Carlos Cabral',
      email,
      passwordHash: await bcrypt.hash('FinCore@2026', 12),
      role: 'USER',
    },
  });
  await prisma.user.create({
    data: {
      name: 'Administrador',
      email: 'admin@fincore.lab',
      passwordHash: await bcrypt.hash('Admin@2026', 12),
      role: 'ADMIN',
    },
  });

  const categories = await Promise.all(
    [
      { name: 'Salário', kind: 'INCOME' as const, color: '#0e7c5b', icon: 'briefcase' },
      { name: 'Freelance', kind: 'INCOME' as const, color: '#2f9e44', icon: 'laptop' },
      { name: 'Moradia', kind: 'EXPENSE' as const, color: '#e8590c', icon: 'home' },
      { name: 'Alimentação', kind: 'EXPENSE' as const, color: '#d6336c', icon: 'cart' },
      { name: 'Transporte', kind: 'EXPENSE' as const, color: '#1971c2', icon: 'car' },
      { name: 'Assinaturas', kind: 'EXPENSE' as const, color: '#7048e8', icon: 'repeat' },
      { name: 'Lazer', kind: 'EXPENSE' as const, color: '#f08c00', icon: 'ticket' },
    ].map((category) => prisma.category.create({ data: { userId: user.id, ...category } })),
  );
  const byName = new Map(categories.map((c) => [c.name, c.id]));

  const checking = await prisma.account.create({
    data: { userId: user.id, name: 'Conta corrente', type: 'CHECKING', color: '#0e7c5b' },
  });
  const savings = await prisma.account.create({
    data: { userId: user.id, name: 'Reserva', type: 'SAVINGS', color: '#1971c2' },
  });
  const wallet = await prisma.account.create({
    data: { userId: user.id, name: 'Carteira', type: 'CASH', color: '#f08c00' },
  });

  const now = new Date();
  const day = (offset: number) =>
    new Date(now.getFullYear(), now.getMonth(), Math.max(1, now.getDate() - offset));

  const entries: Array<{
    accountId: string;
    category: string;
    type: 'INCOME' | 'EXPENSE';
    amountCents: number;
    description: string;
    date: Date;
  }> = [
    { accountId: checking.id, category: 'Salário', type: 'INCOME', amountCents: 500000, description: 'Salário do mês', date: day(20) },
    { accountId: checking.id, category: 'Moradia', type: 'EXPENSE', amountCents: 175000, description: 'Moradia e condomínio', date: day(18) },
    { accountId: checking.id, category: 'Alimentação', type: 'EXPENSE', amountCents: 64230, description: 'Mercado', date: day(12) },
    { accountId: checking.id, category: 'Transporte', type: 'EXPENSE', amountCents: 28000, description: 'Combustível e pedágio', date: day(9) },
    { accountId: checking.id, category: 'Assinaturas', type: 'EXPENSE', amountCents: 8990, description: 'Streaming e nuvem', date: day(6) },
    { accountId: checking.id, category: 'Freelance', type: 'INCOME', amountCents: 85000, description: 'Projeto freelance', date: day(4) },
    { accountId: wallet.id, category: 'Lazer', type: 'EXPENSE', amountCents: 12000, description: 'Cinema', date: day(2) },
  ];

  for (const entry of entries) {
    await prisma.transaction.create({
      data: {
        userId: user.id,
        accountId: entry.accountId,
        categoryId: byName.get(entry.category),
        type: entry.type,
        amountCents: entry.amountCents,
        description: entry.description,
        date: entry.date,
      },
    });
    await prisma.account.update({
      where: { id: entry.accountId },
      data: {
        balanceCents: { increment: entry.type === 'INCOME' ? entry.amountCents : -entry.amountCents },
      },
    });
  }

  // Transferência de exemplo: R$ 800,00 da conta corrente para a reserva.
  const transfer = await prisma.transfer.create({
    data: {
      userId: user.id,
      fromAccountId: checking.id,
      toAccountId: savings.id,
      amountCents: 80000,
      description: 'Guardar na reserva',
      date: day(3),
      idempotencyKey: 'seed-transfer-0001',
    },
  });
  await prisma.transaction.createMany({
    data: [
      {
        userId: user.id, accountId: checking.id, transferId: transfer.id,
        type: 'TRANSFER_OUT', amountCents: 80000,
        description: 'Guardar na reserva → Reserva', date: day(3),
      },
      {
        userId: user.id, accountId: savings.id, transferId: transfer.id,
        type: 'TRANSFER_IN', amountCents: 80000,
        description: 'Guardar na reserva ← Conta corrente', date: day(3),
      },
    ],
  });
  await prisma.account.update({
    where: { id: checking.id },
    data: { balanceCents: { increment: -80000 } },
  });
  await prisma.account.update({
    where: { id: savings.id },
    data: { balanceCents: { increment: 80000 } },
  });
  await prisma.account.update({
    where: { id: wallet.id },
    data: { balanceCents: { increment: 30000 } },
  });
  await prisma.transaction.create({
    data: {
      userId: user.id, accountId: wallet.id, type: 'INCOME', amountCents: 30000,
      description: 'Saldo inicial', date: day(21),
    },
  });

  console.log('Seed concluído. Acesso inicial: carlos@fincore.lab / FinCore@2026');
  console.log('Admin: admin@fincore.lab / Admin@2026');
}

main()
  .catch((error) => {
    console.error(error);
    process.exit(1);
  })
  .finally(() => prisma.$disconnect());
