/**
 * Prisma em memória para os testes: implementa só os métodos que
 * AuthService e FinanceService usam, com a mesma semântica de
 * incrementos, unicidade e transação (rollback em caso de erro).
 */
let sequence = 0;
const nextId = (prefix: string) => `${prefix}_${++sequence}`;

function matches(row: any, where: any = {}): boolean {
  return Object.entries(where).every(([key, value]: [string, any]) => {
    if (value && typeof value === 'object' && !(value instanceof Date)) {
      if ('in' in value) return value.in.includes(row[key]);
      if ('contains' in value) {
        return String(row[key] ?? '').toLowerCase().includes(String(value.contains).toLowerCase());
      }
      if ('gte' in value || 'lt' in value || 'lte' in value) {
        const time = new Date(row[key]).getTime();
        if (value.gte && time < new Date(value.gte).getTime()) return false;
        if (value.lt && time >= new Date(value.lt).getTime()) return false;
        if (value.lte && time > new Date(value.lte).getTime()) return false;
        return true;
      }
      return true;
    }
    return row[key] === value;
  });
}

class Table {
  rows: any[] = [];
  constructor(
    private readonly prefix: string,
    private readonly defaults: () => Record<string, any> = () => ({}),
  ) {}

  async create({ data }: any) {
    const row = {
      id: nextId(this.prefix),
      createdAt: new Date(),
      updatedAt: new Date(),
      ...this.defaults(),
      ...data,
    };
    this.rows.push(row);
    return row;
  }

  async createMany({ data }: any) {
    for (const item of data) await this.create({ data: item });
    return { count: data.length };
  }

  async findUnique({ where, include }: any) {
    const row = this.rows.find((candidate) => matches(candidate, where));
    return row ? this.withIncludes(row, include) : null;
  }

  async findFirst({ where, include }: any = {}) {
    const row = this.rows.find((candidate) => matches(candidate, where));
    return row ? this.withIncludes(row, include) : null;
  }

  async findMany({ where, include, skip = 0, take }: any = {}) {
    const found = this.rows.filter((candidate) => matches(candidate, where));
    const sliced = take === undefined ? found.slice(skip) : found.slice(skip, skip + take);
    return sliced.map((row) => this.withIncludes(row, include));
  }

  async count({ where }: any = {}) {
    return this.rows.filter((candidate) => matches(candidate, where)).length;
  }

  async update({ where, data }: any) {
    const row = this.rows.find((candidate) => matches(candidate, where));
    if (!row) throw new Error('Registro não encontrado no fake.');
    for (const [key, value] of Object.entries<any>(data)) {
      if (value && typeof value === 'object' && 'increment' in value) {
        row[key] = (row[key] ?? 0) + value.increment;
      } else {
        row[key] = value;
      }
    }
    row.updatedAt = new Date();
    return row;
  }

  async updateMany({ where, data }: any) {
    const found = this.rows.filter((candidate) => matches(candidate, where));
    for (const row of found) Object.assign(row, data);
    return { count: found.length };
  }

  async delete({ where }: any) {
    const index = this.rows.findIndex((candidate) => matches(candidate, where));
    if (index < 0) throw new Error('Registro não encontrado no fake.');
    const [removed] = this.rows.splice(index, 1);
    return removed;
  }

  private withIncludes(row: any, include: any) {
    if (!include) return row;
    const copy = { ...row };
    if (include.user && this.owner) {
      copy.user = this.owner.user.rows.find((u: any) => u.id === row.userId);
    }
    if (include.account && this.owner) {
      copy.account = this.owner.account.rows.find((a: any) => a.id === row.accountId) ?? null;
    }
    if (include.category && this.owner) {
      copy.category = this.owner.category.rows.find((c: any) => c.id === row.categoryId) ?? null;
    }
    if (include.fromAccount && this.owner) {
      copy.fromAccount = this.owner.account.rows.find((a: any) => a.id === row.fromAccountId) ?? null;
    }
    if (include.toAccount && this.owner) {
      copy.toAccount = this.owner.account.rows.find((a: any) => a.id === row.toAccountId) ?? null;
    }
    return copy;
  }

  owner: FakePrisma | null = null;
}

export class FakePrisma {
  user = new Table('usr', () => ({ role: 'USER' }));
  refreshToken = new Table('rtk', () => ({ revokedAt: null }));
  account = new Table('acc', () => ({ balanceCents: 0, archived: false, color: '#0e7c5b', type: 'CHECKING' }));
  category = new Table('cat', () => ({ color: '#64748b', icon: 'tag' }));
  transaction = new Table('txn', () => ({ categoryId: null, transferId: null }));
  transfer = new Table('trf');

  constructor() {
    for (const table of [this.user, this.refreshToken, this.account, this.category, this.transaction, this.transfer]) {
      table.owner = this;
    }
  }

  /** Transação com rollback: restaura o estado se o callback lançar erro. */
  async $transaction<T>(callback: (tx: FakePrisma) => Promise<T>): Promise<T> {
    const snapshot = [this.user, this.refreshToken, this.account, this.category, this.transaction, this.transfer].map(
      (table) => structuredClone(table.rows),
    );
    try {
      return await callback(this);
    } catch (error) {
      [this.user, this.refreshToken, this.account, this.category, this.transaction, this.transfer].forEach(
        (table, index) => {
          table.rows = snapshot[index];
        },
      );
      throw error;
    }
  }
}
