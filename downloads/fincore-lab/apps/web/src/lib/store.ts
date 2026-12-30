/**
 * Camada de dados do FinCore Lab.
 *
 * A interface `Store` tem duas implementações com o mesmo comportamento:
 * - LocalStore: roda 100% no navegador, com persistência em localStorage.
 *   É o modo da página pública no GitHub Pages (hospedagem estática,
 *   sem servidor). A senha é guardada como hash SHA-256 com salt —
 *   nunca em texto puro — mas, sem servidor, isso protege apenas
 *   contra leitura casual do armazenamento local.
 * - ApiStore: fala com a API NestJS + PostgreSQL do repositório
 *   (JWT + refresh token). Ative com VITE_API_URL no build.
 */

export type Role = 'USER' | 'ADMIN';
export type AccountType = 'CHECKING' | 'SAVINGS' | 'CASH' | 'CREDIT_CARD' | 'INVESTMENT';
export type CategoryKind = 'INCOME' | 'EXPENSE';
export type TransactionType = 'INCOME' | 'EXPENSE' | 'TRANSFER_IN' | 'TRANSFER_OUT';

export interface User { id: string; name: string; email: string; role: Role }
export interface Account { id: string; name: string; type: AccountType; color: string; balanceCents: number; archived?: boolean }
export interface Category { id: string; name: string; kind: CategoryKind; color: string; icon: string }
export interface Transaction {
  id: string; accountId: string; categoryId: string | null; transferId: string | null;
  type: TransactionType; amountCents: number; description: string; date: string;
  account?: { id: string; name: string; color: string };
  category?: { id: string; name: string; color: string; icon: string } | null;
}
export interface Transfer {
  id: string; fromAccountId: string; toAccountId: string; amountCents: number;
  description: string; date: string;
  fromAccount?: { id: string; name: string }; toAccount?: { id: string; name: string };
}
export interface Dashboard {
  month: string; totalBalanceCents: number; incomeCents: number; expenseCents: number; netCents: number;
  accounts: Account[]; recentTransactions: Transaction[];
  expensesByCategory: Array<{ category: Category | null; totalCents: number }>;
  series: Array<{ month: string; label: string; incomeCents: number; expenseCents: number }>;
}
export interface TransactionPage { items: Transaction[]; total: number; page: number; pageSize: number; totalPages: number }
export interface TransactionFilters { accountId?: string; categoryId?: string; type?: string; search?: string; page?: number; pageSize?: number }

export interface Store {
  readonly mode: 'local' | 'api';
  currentUser(): User | null;
  register(name: string, email: string, password: string): Promise<User>;
  login(email: string, password: string): Promise<User>;
  logout(): Promise<void>;
  listAccounts(): Promise<Account[]>;
  createAccount(input: { name: string; type: AccountType; color: string; initialBalanceCents: number }): Promise<Account>;
  updateAccount(id: string, input: { name?: string; type?: AccountType; color?: string }): Promise<Account>;
  deleteAccount(id: string): Promise<void>;
  listCategories(): Promise<Category[]>;
  createCategory(input: { name: string; kind: CategoryKind; color: string }): Promise<Category>;
  updateCategory(id: string, input: { name?: string; color?: string }): Promise<Category>;
  deleteCategory(id: string): Promise<void>;
  listTransactions(filters: TransactionFilters): Promise<TransactionPage>;
  createTransaction(input: { accountId: string; categoryId: string | null; type: 'INCOME' | 'EXPENSE'; amountCents: number; description: string; date: string }): Promise<Transaction>;
  updateTransaction(id: string, input: Partial<{ accountId: string; categoryId: string | null; type: 'INCOME' | 'EXPENSE'; amountCents: number; description: string; date: string }>): Promise<Transaction>;
  deleteTransaction(id: string): Promise<void>;
  listTransfers(): Promise<Transfer[]>;
  createTransfer(input: { fromAccountId: string; toAccountId: string; amountCents: number; description: string; date: string; idempotencyKey: string }): Promise<{ transfer: Transfer; duplicated: boolean }>;
  deleteTransfer(id: string): Promise<void>;
  dashboard(month?: string): Promise<Dashboard>;
}

export const ACCOUNT_TYPE_LABELS: Record<AccountType, string> = {
  CHECKING: 'Conta corrente',
  SAVINGS: 'Poupança / reserva',
  CASH: 'Dinheiro / carteira',
  CREDIT_CARD: 'Cartão de crédito',
  INVESTMENT: 'Investimento',
};

export function formatBRL(cents: number): string {
  return (cents / 100).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
}

export function parseMoneyToCents(value: string): number {
  const clean = value.trim().replace(/[R$\s]/g, '');
  if (!clean) return 0;
  const normalized = clean.includes(',') ? clean.replace(/\./g, '').replace(',', '.') : clean;
  const parsed = Number(normalized);
  return Number.isFinite(parsed) ? Math.round(parsed * 100) : 0;
}

export function centsToInput(cents: number): string {
  return (cents / 100).toFixed(2).replace('.', ',');
}

function uid(prefix: string): string {
  return `${prefix}_${Math.random().toString(36).slice(2, 10)}${Date.now().toString(36)}`;
}

async function sha256(text: string): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text));
  return Array.from(new Uint8Array(digest)).map((b) => b.toString(16).padStart(2, '0')).join('');
}

// ---------------------------------------------------------------------------
// Modo local (navegador)
// ---------------------------------------------------------------------------

interface LocalUser extends User { salt: string; passwordHash: string }
interface LocalData {
  users: LocalUser[];
  accounts: Array<Account & { userId: string }>;
  categories: Array<Category & { userId: string }>;
  transactions: Array<Transaction & { userId: string; createdAt: string }>;
  transfers: Array<Transfer & { userId: string; idempotencyKey: string }>;
}

const DATA_KEY = 'fincore-lab:data:v1';
const SESSION_KEY = 'fincore-lab:session:v1';

const DEFAULT_CATEGORIES: Array<Omit<Category, 'id'>> = [
  { name: 'Salário', kind: 'INCOME', color: '#0e7c5b', icon: 'briefcase' },
  { name: 'Freelance', kind: 'INCOME', color: '#2f9e44', icon: 'laptop' },
  { name: 'Outras receitas', kind: 'INCOME', color: '#66a80f', icon: 'plus' },
  { name: 'Moradia', kind: 'EXPENSE', color: '#e8590c', icon: 'home' },
  { name: 'Alimentação', kind: 'EXPENSE', color: '#d6336c', icon: 'cart' },
  { name: 'Transporte', kind: 'EXPENSE', color: '#1971c2', icon: 'car' },
  { name: 'Assinaturas', kind: 'EXPENSE', color: '#7048e8', icon: 'repeat' },
  { name: 'Lazer', kind: 'EXPENSE', color: '#f08c00', icon: 'ticket' },
  { name: 'Outras despesas', kind: 'EXPENSE', color: '#64748b', icon: 'tag' },
];

class LocalStore implements Store {
  readonly mode = 'local' as const;
  private data: LocalData;
  private sessionUserId: string | null;

  constructor() {
    const raw = localStorage.getItem(DATA_KEY);
    this.data = raw ? (JSON.parse(raw) as LocalData) : { users: [], accounts: [], categories: [], transactions: [], transfers: [] };
    this.sessionUserId = localStorage.getItem(SESSION_KEY);
    void this.ensureSeedUser();
  }

  private save(): void {
    localStorage.setItem(DATA_KEY, JSON.stringify(this.data));
  }

  /** Usuário de acesso inicial, criado na primeira visita com dados de partida. */
  private async ensureSeedUser(): Promise<void> {
    if (this.data.users.some((u) => u.email === 'carlos@fincore.lab')) return;
    const salt = uid('salt');
    const user: LocalUser = {
      id: uid('usr'), name: 'Carlos Cabral', email: 'carlos@fincore.lab', role: 'USER',
      salt, passwordHash: await sha256(`${salt}:FinCore@2026`),
    };
    this.data.users.push(user);
    const categories = DEFAULT_CATEGORIES.map((c) => ({ ...c, id: uid('cat'), userId: user.id }));
    this.data.categories.push(...categories);
    const byName = new Map(categories.map((c) => [c.name, c.id]));

    const checking: Account & { userId: string } = { id: uid('acc'), userId: user.id, name: 'Conta corrente', type: 'CHECKING', color: '#0e7c5b', balanceCents: 0 };
    const savings: Account & { userId: string } = { id: uid('acc'), userId: user.id, name: 'Reserva', type: 'SAVINGS', color: '#1971c2', balanceCents: 0 };
    const wallet: Account & { userId: string } = { id: uid('acc'), userId: user.id, name: 'Carteira', type: 'CASH', color: '#f08c00', balanceCents: 0 };
    this.data.accounts.push(checking, savings, wallet);

    const now = new Date();
    const day = (offset: number) => new Date(now.getFullYear(), now.getMonth(), Math.max(1, now.getDate() - offset), 12).toISOString();
    const add = (account: typeof checking, category: string | null, type: TransactionType, amountCents: number, description: string, date: string, transferId: string | null = null) => {
      this.data.transactions.push({
        id: uid('txn'), userId: user.id, accountId: account.id,
        categoryId: category ? byName.get(category) ?? null : null, transferId,
        type, amountCents, description, date, createdAt: date,
      });
      account.balanceCents += type === 'INCOME' || type === 'TRANSFER_IN' ? amountCents : -amountCents;
    };

    add(checking, 'Salário', 'INCOME', 500000, 'Salário do mês', day(20));
    add(checking, 'Moradia', 'EXPENSE', 175000, 'Moradia e condomínio', day(18));
    add(checking, 'Alimentação', 'EXPENSE', 64230, 'Mercado', day(12));
    add(checking, 'Transporte', 'EXPENSE', 28000, 'Combustível e pedágio', day(9));
    add(checking, 'Assinaturas', 'EXPENSE', 8990, 'Streaming e nuvem', day(6));
    add(checking, 'Freelance', 'INCOME', 85000, 'Projeto freelance', day(4));
    add(wallet, null, 'INCOME', 30000, 'Saldo inicial', day(21));
    add(wallet, 'Lazer', 'EXPENSE', 12000, 'Cinema', day(2));

    const transfer: Transfer & { userId: string; idempotencyKey: string } = {
      id: uid('trf'), userId: user.id, fromAccountId: checking.id, toAccountId: savings.id,
      amountCents: 80000, description: 'Guardar na reserva', date: day(3), idempotencyKey: 'seed-transfer-0001',
    };
    this.data.transfers.push(transfer);
    add(checking, null, 'TRANSFER_OUT', 80000, 'Guardar na reserva → Reserva', day(3), transfer.id);
    add(savings, null, 'TRANSFER_IN', 80000, 'Guardar na reserva ← Conta corrente', day(3), transfer.id);
    this.save();
  }

  currentUser(): User | null {
    const user = this.data.users.find((u) => u.id === this.sessionUserId);
    return user ? { id: user.id, name: user.name, email: user.email, role: user.role } : null;
  }

  private requireUser(): LocalUser {
    const user = this.data.users.find((u) => u.id === this.sessionUserId);
    if (!user) throw new Error('Faça login para continuar.');
    return user;
  }

  async register(name: string, email: string, password: string): Promise<User> {
    const normalized = email.trim().toLowerCase();
    if (this.data.users.some((u) => u.email === normalized)) {
      throw new Error('Já existe uma conta com este e-mail.');
    }
    const salt = uid('salt');
    const user: LocalUser = {
      id: uid('usr'), name: name.trim(), email: normalized, role: 'USER',
      salt, passwordHash: await sha256(`${salt}:${password}`),
    };
    this.data.users.push(user);
    this.data.categories.push(...DEFAULT_CATEGORIES.map((c) => ({ ...c, id: uid('cat'), userId: user.id })));
    this.sessionUserId = user.id;
    localStorage.setItem(SESSION_KEY, user.id);
    this.save();
    return this.currentUser()!;
  }

  async login(email: string, password: string): Promise<User> {
    await this.ensureSeedUser();
    const user = this.data.users.find((u) => u.email === email.trim().toLowerCase());
    if (!user || user.passwordHash !== (await sha256(`${user.salt}:${password}`))) {
      throw new Error('E-mail ou senha incorretos.');
    }
    this.sessionUserId = user.id;
    localStorage.setItem(SESSION_KEY, user.id);
    return this.currentUser()!;
  }

  async logout(): Promise<void> {
    this.sessionUserId = null;
    localStorage.removeItem(SESSION_KEY);
  }

  async listAccounts(): Promise<Account[]> {
    const user = this.requireUser();
    return this.data.accounts.filter((a) => a.userId === user.id && !a.archived);
  }

  async createAccount(input: { name: string; type: AccountType; color: string; initialBalanceCents: number }): Promise<Account> {
    const user = this.requireUser();
    const account: Account & { userId: string } = {
      id: uid('acc'), userId: user.id, name: input.name.trim(), type: input.type,
      color: input.color, balanceCents: input.initialBalanceCents,
    };
    this.data.accounts.push(account);
    if (input.initialBalanceCents !== 0) {
      this.data.transactions.push({
        id: uid('txn'), userId: user.id, accountId: account.id, categoryId: null, transferId: null,
        type: input.initialBalanceCents > 0 ? 'INCOME' : 'EXPENSE',
        amountCents: Math.abs(input.initialBalanceCents), description: 'Saldo inicial',
        date: new Date().toISOString(), createdAt: new Date().toISOString(),
      });
    }
    this.save();
    return account;
  }

  async updateAccount(id: string, input: { name?: string; type?: AccountType; color?: string }): Promise<Account> {
    const user = this.requireUser();
    const account = this.data.accounts.find((a) => a.id === id && a.userId === user.id);
    if (!account) throw new Error('Conta não encontrada.');
    Object.assign(account, input);
    this.save();
    return account;
  }

  async deleteAccount(id: string): Promise<void> {
    const user = this.requireUser();
    const account = this.data.accounts.find((a) => a.id === id && a.userId === user.id);
    if (!account) throw new Error('Conta não encontrada.');
    const hasHistory = this.data.transactions.some((t) => t.accountId === id);
    if (hasHistory || account.balanceCents !== 0) account.archived = true;
    else this.data.accounts = this.data.accounts.filter((a) => a.id !== id);
    this.save();
  }

  async listCategories(): Promise<Category[]> {
    const user = this.requireUser();
    return this.data.categories
      .filter((c) => c.userId === user.id)
      .sort((a, b) => a.kind.localeCompare(b.kind) || a.name.localeCompare(b.name));
  }

  async createCategory(input: { name: string; kind: CategoryKind; color: string }): Promise<Category> {
    const user = this.requireUser();
    if (this.data.categories.some((c) => c.userId === user.id && c.kind === input.kind && c.name.toLowerCase() === input.name.trim().toLowerCase())) {
      throw new Error('Já existe uma categoria com este nome neste tipo.');
    }
    const category: Category & { userId: string } = { id: uid('cat'), userId: user.id, name: input.name.trim(), kind: input.kind, color: input.color, icon: 'tag' };
    this.data.categories.push(category);
    this.save();
    return category;
  }

  async updateCategory(id: string, input: { name?: string; color?: string }): Promise<Category> {
    const user = this.requireUser();
    const category = this.data.categories.find((c) => c.id === id && c.userId === user.id);
    if (!category) throw new Error('Categoria não encontrada.');
    Object.assign(category, input);
    this.save();
    return category;
  }

  async deleteCategory(id: string): Promise<void> {
    const user = this.requireUser();
    this.data.categories = this.data.categories.filter((c) => !(c.id === id && c.userId === user.id));
    for (const tx of this.data.transactions) if (tx.categoryId === id) tx.categoryId = null;
    this.save();
  }

  private decorate(tx: Transaction & { userId: string }): Transaction {
    const account = this.data.accounts.find((a) => a.id === tx.accountId);
    const category = tx.categoryId ? this.data.categories.find((c) => c.id === tx.categoryId) : null;
    return {
      ...tx,
      account: account ? { id: account.id, name: account.name, color: account.color } : undefined,
      category: category ? { id: category.id, name: category.name, color: category.color, icon: category.icon } : null,
    };
  }

  async listTransactions(filters: TransactionFilters): Promise<TransactionPage> {
    const user = this.requireUser();
    const page = filters.page ?? 1;
    const pageSize = filters.pageSize ?? 15;
    let items = this.data.transactions.filter((t) => t.userId === user.id);
    if (filters.accountId) items = items.filter((t) => t.accountId === filters.accountId);
    if (filters.categoryId) items = items.filter((t) => t.categoryId === filters.categoryId);
    if (filters.type) items = items.filter((t) => t.type === filters.type);
    if (filters.search) items = items.filter((t) => t.description.toLowerCase().includes(filters.search!.toLowerCase()));
    items.sort((a, b) => b.date.localeCompare(a.date) || b.createdAt.localeCompare(a.createdAt));
    const total = items.length;
    return {
      items: items.slice((page - 1) * pageSize, page * pageSize).map((t) => this.decorate(t)),
      total, page, pageSize, totalPages: Math.max(1, Math.ceil(total / pageSize)),
    };
  }

  private applyEffect(accountId: string, type: TransactionType, amountCents: number, sign: 1 | -1): void {
    const account = this.data.accounts.find((a) => a.id === accountId);
    if (!account) throw new Error('Conta não encontrada.');
    const effect = type === 'INCOME' || type === 'TRANSFER_IN' ? amountCents : -amountCents;
    account.balanceCents += sign * effect;
  }

  async createTransaction(input: { accountId: string; categoryId: string | null; type: 'INCOME' | 'EXPENSE'; amountCents: number; description: string; date: string }): Promise<Transaction> {
    const user = this.requireUser();
    const tx: Transaction & { userId: string; createdAt: string } = {
      id: uid('txn'), userId: user.id, transferId: null, createdAt: new Date().toISOString(), ...input,
      description: input.description.trim(),
    };
    this.data.transactions.push(tx);
    this.applyEffect(input.accountId, input.type, input.amountCents, 1);
    this.save();
    return this.decorate(tx);
  }

  async updateTransaction(id: string, input: Partial<{ accountId: string; categoryId: string | null; type: 'INCOME' | 'EXPENSE'; amountCents: number; description: string; date: string }>): Promise<Transaction> {
    const user = this.requireUser();
    const tx = this.data.transactions.find((t) => t.id === id && t.userId === user.id);
    if (!tx) throw new Error('Lançamento não encontrado.');
    if (tx.transferId) throw new Error('Lançamentos de transferência não são editáveis; exclua a transferência.');
    this.applyEffect(tx.accountId, tx.type, tx.amountCents, -1);
    Object.assign(tx, input);
    this.applyEffect(tx.accountId, tx.type, tx.amountCents, 1);
    this.save();
    return this.decorate(tx);
  }

  async deleteTransaction(id: string): Promise<void> {
    const user = this.requireUser();
    const tx = this.data.transactions.find((t) => t.id === id && t.userId === user.id);
    if (!tx) throw new Error('Lançamento não encontrado.');
    if (tx.transferId) return this.deleteTransfer(tx.transferId);
    this.applyEffect(tx.accountId, tx.type, tx.amountCents, -1);
    this.data.transactions = this.data.transactions.filter((t) => t.id !== id);
    this.save();
  }

  async listTransfers(): Promise<Transfer[]> {
    const user = this.requireUser();
    return this.data.transfers
      .filter((t) => t.userId === user.id)
      .sort((a, b) => b.date.localeCompare(a.date))
      .map((t) => ({
        ...t,
        fromAccount: this.data.accounts.find((a) => a.id === t.fromAccountId),
        toAccount: this.data.accounts.find((a) => a.id === t.toAccountId),
      }));
  }

  async createTransfer(input: { fromAccountId: string; toAccountId: string; amountCents: number; description: string; date: string; idempotencyKey: string }): Promise<{ transfer: Transfer; duplicated: boolean }> {
    const user = this.requireUser();
    const existing = this.data.transfers.find((t) => t.userId === user.id && t.idempotencyKey === input.idempotencyKey);
    if (existing) return { transfer: existing, duplicated: true };
    const from = this.data.accounts.find((a) => a.id === input.fromAccountId && a.userId === user.id);
    const to = this.data.accounts.find((a) => a.id === input.toAccountId && a.userId === user.id);
    if (!from) throw new Error('Conta de origem não encontrada.');
    if (!to) throw new Error('Conta de destino não encontrada.');
    if (from.id === to.id) throw new Error('A conta de origem e a de destino devem ser diferentes.');
    if (input.amountCents <= 0) throw new Error('O valor da transferência deve ser maior que zero.');
    if (input.amountCents > from.balanceCents) throw new Error('Saldo insuficiente na conta de origem.');

    const description = input.description.trim() || 'Transferência entre contas';
    const transfer: Transfer & { userId: string; idempotencyKey: string } = {
      id: uid('trf'), userId: user.id, fromAccountId: from.id, toAccountId: to.id,
      amountCents: input.amountCents, description, date: input.date, idempotencyKey: input.idempotencyKey,
    };
    this.data.transfers.push(transfer);
    const now = new Date().toISOString();
    this.data.transactions.push(
      { id: uid('txn'), userId: user.id, accountId: from.id, categoryId: null, transferId: transfer.id, type: 'TRANSFER_OUT', amountCents: input.amountCents, description: `${description} → ${to.name}`, date: input.date, createdAt: now },
      { id: uid('txn'), userId: user.id, accountId: to.id, categoryId: null, transferId: transfer.id, type: 'TRANSFER_IN', amountCents: input.amountCents, description: `${description} ← ${from.name}`, date: input.date, createdAt: now },
    );
    from.balanceCents -= input.amountCents;
    to.balanceCents += input.amountCents;
    this.save();
    return { transfer, duplicated: false };
  }

  async deleteTransfer(id: string): Promise<void> {
    const user = this.requireUser();
    const transfer = this.data.transfers.find((t) => t.id === id && t.userId === user.id);
    if (!transfer) throw new Error('Transferência não encontrada.');
    const from = this.data.accounts.find((a) => a.id === transfer.fromAccountId);
    const to = this.data.accounts.find((a) => a.id === transfer.toAccountId);
    if (from) from.balanceCents += transfer.amountCents;
    if (to) to.balanceCents -= transfer.amountCents;
    this.data.transactions = this.data.transactions.filter((t) => t.transferId !== id);
    this.data.transfers = this.data.transfers.filter((t) => t.id !== id);
    this.save();
  }

  async dashboard(month?: string): Promise<Dashboard> {
    const user = this.requireUser();
    const reference = month ? new Date(`${month}-01T12:00:00`) : new Date();
    const inMonth = (date: string, offset = 0) => {
      const d = new Date(date);
      const target = new Date(reference.getFullYear(), reference.getMonth() + offset, 1);
      return d.getFullYear() === target.getFullYear() && d.getMonth() === target.getMonth();
    };
    const mine = this.data.transactions.filter((t) => t.userId === user.id);
    const monthTxs = mine.filter((t) => inMonth(t.date));
    const incomeCents = monthTxs.filter((t) => t.type === 'INCOME').reduce((s, t) => s + t.amountCents, 0);
    const expenseCents = monthTxs.filter((t) => t.type === 'EXPENSE').reduce((s, t) => s + t.amountCents, 0);
    const accounts = await this.listAccounts();

    const byCategory = new Map<string | null, number>();
    for (const tx of monthTxs.filter((t) => t.type === 'EXPENSE')) {
      byCategory.set(tx.categoryId, (byCategory.get(tx.categoryId) ?? 0) + tx.amountCents);
    }
    const expensesByCategory = Array.from(byCategory.entries())
      .map(([categoryId, totalCents]) => ({
        category: categoryId ? this.data.categories.find((c) => c.id === categoryId) ?? null : null,
        totalCents,
      }))
      .sort((a, b) => b.totalCents - a.totalCents)
      .slice(0, 6);

    const series = Array.from({ length: 6 }, (_, index) => {
      const offset = index - 5;
      const date = new Date(reference.getFullYear(), reference.getMonth() + offset, 1);
      const txs = mine.filter((t) => inMonth(t.date, offset));
      return {
        month: `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}`,
        label: date.toLocaleDateString('pt-BR', { month: 'short' }).replace('.', ''),
        incomeCents: txs.filter((t) => t.type === 'INCOME').reduce((s, t) => s + t.amountCents, 0),
        expenseCents: txs.filter((t) => t.type === 'EXPENSE').reduce((s, t) => s + t.amountCents, 0),
      };
    });

    return {
      month: `${reference.getFullYear()}-${String(reference.getMonth() + 1).padStart(2, '0')}`,
      totalBalanceCents: accounts.reduce((s, a) => s + a.balanceCents, 0),
      incomeCents, expenseCents, netCents: incomeCents - expenseCents,
      accounts,
      recentTransactions: [...mine]
        .sort((a, b) => b.date.localeCompare(a.date) || b.createdAt.localeCompare(a.createdAt))
        .slice(0, 8)
        .map((t) => this.decorate(t)),
      expensesByCategory,
      series,
    };
  }
}

// ---------------------------------------------------------------------------
// Modo API (NestJS + PostgreSQL)
// ---------------------------------------------------------------------------

class ApiStore implements Store {
  readonly mode = 'api' as const;
  private user: User | null = null;

  constructor(private readonly baseUrl: string) {
    const raw = localStorage.getItem('fincore-lab:api-user');
    if (raw) this.user = JSON.parse(raw) as User;
  }

  currentUser(): User | null {
    return localStorage.getItem('fincore-lab:access-token') ? this.user : null;
  }

  private async request<T>(path: string, options: RequestInit = {}, retry = true): Promise<T> {
    const token = localStorage.getItem('fincore-lab:access-token');
    const response = await fetch(`${this.baseUrl}${path}`, {
      ...options,
      headers: {
        'Content-Type': 'application/json',
        ...(token ? { Authorization: `Bearer ${token}` } : {}),
        ...(options.headers ?? {}),
      },
    });
    if (response.status === 401 && retry && localStorage.getItem('fincore-lab:refresh-token')) {
      await this.refreshSession();
      return this.request<T>(path, options, false);
    }
    const body = (await response.json().catch(() => ({}))) as any;
    if (!response.ok) {
      throw new Error(Array.isArray(body.message) ? body.message.join('; ') : body.message ?? 'Erro ao falar com a API.');
    }
    return body as T;
  }

  private saveSession(result: { user: User; accessToken: string; refreshToken: string }): User {
    this.user = result.user;
    localStorage.setItem('fincore-lab:access-token', result.accessToken);
    localStorage.setItem('fincore-lab:refresh-token', result.refreshToken);
    localStorage.setItem('fincore-lab:api-user', JSON.stringify(result.user));
    return result.user;
  }

  private async refreshSession(): Promise<void> {
    const refreshToken = localStorage.getItem('fincore-lab:refresh-token');
    const response = await fetch(`${this.baseUrl}/auth/refresh`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ refreshToken }),
    });
    if (!response.ok) throw new Error('Sessão expirada. Faça login novamente.');
    this.saveSession(await response.json());
  }

  async register(name: string, email: string, password: string): Promise<User> {
    return this.saveSession(await this.request('/auth/register', { method: 'POST', body: JSON.stringify({ name, email, password }) }, false));
  }

  async login(email: string, password: string): Promise<User> {
    return this.saveSession(await this.request('/auth/login', { method: 'POST', body: JSON.stringify({ email, password }) }, false));
  }

  async logout(): Promise<void> {
    const refreshToken = localStorage.getItem('fincore-lab:refresh-token');
    if (refreshToken) {
      await this.request('/auth/logout', { method: 'POST', body: JSON.stringify({ refreshToken }) }, false).catch(() => undefined);
    }
    this.user = null;
    localStorage.removeItem('fincore-lab:access-token');
    localStorage.removeItem('fincore-lab:refresh-token');
    localStorage.removeItem('fincore-lab:api-user');
  }

  listAccounts() { return this.request<Account[]>('/accounts'); }
  createAccount(input: { name: string; type: AccountType; color: string; initialBalanceCents: number }) {
    return this.request<Account>('/accounts', { method: 'POST', body: JSON.stringify(input) });
  }
  updateAccount(id: string, input: { name?: string; type?: AccountType; color?: string }) {
    return this.request<Account>(`/accounts/${id}`, { method: 'PATCH', body: JSON.stringify(input) });
  }
  async deleteAccount(id: string) { await this.request(`/accounts/${id}`, { method: 'DELETE' }); }
  listCategories() { return this.request<Category[]>('/categories'); }
  createCategory(input: { name: string; kind: CategoryKind; color: string }) {
    return this.request<Category>('/categories', { method: 'POST', body: JSON.stringify(input) });
  }
  updateCategory(id: string, input: { name?: string; color?: string }) {
    return this.request<Category>(`/categories/${id}`, { method: 'PATCH', body: JSON.stringify(input) });
  }
  async deleteCategory(id: string) { await this.request(`/categories/${id}`, { method: 'DELETE' }); }
  listTransactions(filters: TransactionFilters) {
    const params = new URLSearchParams();
    for (const [key, value] of Object.entries(filters)) if (value !== undefined && value !== '') params.set(key, String(value));
    return this.request<TransactionPage>(`/transactions?${params.toString()}`);
  }
  createTransaction(input: { accountId: string; categoryId: string | null; type: 'INCOME' | 'EXPENSE'; amountCents: number; description: string; date: string }) {
    return this.request<Transaction>('/transactions', { method: 'POST', body: JSON.stringify(input) });
  }
  updateTransaction(id: string, input: Partial<{ accountId: string; categoryId: string | null; type: 'INCOME' | 'EXPENSE'; amountCents: number; description: string; date: string }>) {
    return this.request<Transaction>(`/transactions/${id}`, { method: 'PATCH', body: JSON.stringify(input) });
  }
  async deleteTransaction(id: string) { await this.request(`/transactions/${id}`, { method: 'DELETE' }); }
  listTransfers() { return this.request<Transfer[]>('/transfers?pageSize=50'); }
  createTransfer(input: { fromAccountId: string; toAccountId: string; amountCents: number; description: string; date: string; idempotencyKey: string }) {
    return this.request<{ transfer: Transfer; duplicated: boolean }>('/transfers', { method: 'POST', body: JSON.stringify(input) });
  }
  async deleteTransfer(id: string) { await this.request(`/transfers/${id}`, { method: 'DELETE' }); }
  dashboard(month?: string) {
    return this.request<Dashboard>(`/dashboard/summary${month ? `?month=${month}` : ''}`);
  }
}

const apiUrl = (import.meta.env.VITE_API_URL as string | undefined)?.replace(/\/$/, '');
export const store: Store = apiUrl ? new ApiStore(apiUrl) : new LocalStore();
