import { FormEvent, useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  ACCOUNT_TYPE_LABELS, Account, AccountType, Category, CategoryKind, Dashboard,
  formatBRL, parseMoneyToCents, centsToInput, store, Transaction, Transfer, User,
} from './lib/store';

type View = 'inicio' | 'extrato' | 'contas' | 'categorias' | 'transferencias';

const COLORS = ['#0e7c5b', '#1971c2', '#7048e8', '#d6336c', '#e8590c', '#f08c00', '#0ca678', '#64748b'];

function todayInput(): string {
  return new Date().toISOString().slice(0, 10);
}
function monthLabel(month: string): string {
  const [year, m] = month.split('-').map(Number);
  return new Date(year, m - 1, 1).toLocaleDateString('pt-BR', { month: 'long', year: 'numeric' });
}
function dateLabel(iso: string): string {
  return new Date(iso).toLocaleDateString('pt-BR', { day: '2-digit', month: 'short' }).replace('.', '');
}
function signedAmount(tx: Transaction): string {
  const positive = tx.type === 'INCOME' || tx.type === 'TRANSFER_IN';
  return `${positive ? '+' : '−'} ${formatBRL(tx.amountCents)}`;
}

export default function App() {
  const [user, setUser] = useState<User | null>(() => store.currentUser());
  if (!user) return <AuthScreen onAuth={setUser} />;
  return <Shell user={user} onLogout={() => setUser(null)} />;
}

// ---------------------------------------------------------------------------
// Login / cadastro
// ---------------------------------------------------------------------------

function AuthScreen({ onAuth }: { onAuth: (user: User) => void }) {
  const [mode, setMode] = useState<'login' | 'register'>('login');
  const [name, setName] = useState('');
  const [email, setEmail] = useState('carlos@fincore.lab');
  const [password, setPassword] = useState('FinCore@2026');
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);

  async function submit(event: FormEvent) {
    event.preventDefault();
    setBusy(true);
    setError('');
    try {
      const user = mode === 'login'
        ? await store.login(email, password)
        : await store.register(name, email, password);
      onAuth(user);
    } catch (err) {
      setError(err instanceof Error ? err.message : 'Não foi possível continuar.');
    } finally {
      setBusy(false);
    }
  }

  return (
    <main className="auth-page">
      <section className="auth-brand">
        <div className="logo" aria-hidden="true"><span>₣</span></div>
        <h1>FinCore Lab</h1>
        <p>Contas, categorias, lançamentos e transferências em um só lugar — para enxergar para onde o dinheiro está indo, sem planilha confusa.</p>
        <ul className="auth-points">
          <li>Saldo de cada conta sempre atualizado a cada lançamento</li>
          <li>Transferência entre contas sem duplicar no clique duplo</li>
          <li>Extrato com busca, filtros e resumo do mês</li>
        </ul>
      </section>
      <section className="auth-card">
        <div className="tabs" role="tablist">
          <button className={mode === 'login' ? 'tab active' : 'tab'} onClick={() => setMode('login')}>Entrar</button>
          <button className={mode === 'register' ? 'tab active' : 'tab'} onClick={() => setMode('register')}>Criar conta</button>
        </div>
        <form onSubmit={submit} className="form">
          {mode === 'register' && (
            <label>Nome
              <input value={name} onChange={(e) => setName(e.target.value)} placeholder="Seu nome" required />
            </label>
          )}
          <label>E-mail
            <input type="email" value={email} onChange={(e) => setEmail(e.target.value)} placeholder="voce@email.com" required />
          </label>
          <label>Senha
            <input type="password" value={password} onChange={(e) => setPassword(e.target.value)} placeholder="Sua senha" required minLength={mode === 'register' ? 8 : 1} />
          </label>
          {error && <p className="error" role="alert">{error}</p>}
          <button className="btn primary big" disabled={busy}>
            {busy ? 'Aguarde…' : mode === 'login' ? 'Entrar' : 'Criar minha conta'}
          </button>
        </form>
        {mode === 'login' && (
          <div className="access-hint">
            <strong>Acesso inicial para conhecer o sistema</strong>
            <span>E-mail: carlos@fincore.lab</span>
            <span>Senha: FinCore@2026</span>
            <small>Já vem preenchido acima — é só clicar em Entrar. Ou crie sua própria conta na aba ao lado.</small>
          </div>
        )}
      </section>
    </main>
  );
}

// ---------------------------------------------------------------------------
// Estrutura principal
// ---------------------------------------------------------------------------

function Shell({ user, onLogout }: { user: User; onLogout: () => void }) {
  const [view, setView] = useState<View>('inicio');
  const [accounts, setAccounts] = useState<Account[]>([]);
  const [categories, setCategories] = useState<Category[]>([]);
  const [dashboard, setDashboard] = useState<Dashboard | null>(null);
  const [month, setMonth] = useState(() => todayInput().slice(0, 7));
  const [notice, setNotice] = useState('');
  const [error, setError] = useState('');
  const [txModal, setTxModal] = useState<Transaction | 'new' | null>(null);
  const [transferModal, setTransferModal] = useState(false);

  const refresh = useCallback(async () => {
    const [accs, cats, dash] = await Promise.all([
      store.listAccounts(), store.listCategories(), store.dashboard(month),
    ]);
    setAccounts(accs);
    setCategories(cats);
    setDashboard(dash);
  }, [month]);

  useEffect(() => { void refresh().catch((e) => setError(e.message)); }, [refresh]);

  const flash = (message: string) => {
    setNotice(message);
    setError('');
    window.setTimeout(() => setNotice(''), 4000);
  };
  const fail = (err: unknown) => setError(err instanceof Error ? err.message : 'Algo deu errado.');

  async function logout() {
    await store.logout();
    onLogout();
  }

  const nav: Array<{ id: View; label: string; icon: string }> = [
    { id: 'inicio', label: 'Início', icon: '⌂' },
    { id: 'extrato', label: 'Extrato', icon: '≡' },
    { id: 'contas', label: 'Contas', icon: '▣' },
    { id: 'categorias', label: 'Categorias', icon: '◆' },
    { id: 'transferencias', label: 'Transferências', icon: '⇄' },
  ];

  return (
    <div className="shell">
      <aside className="sidebar">
        <div className="brand">
          <div className="logo small" aria-hidden="true"><span>₣</span></div>
          <div><strong>FinCore Lab</strong><small>controle financeiro</small></div>
        </div>
        <nav>
          {nav.map((item) => (
            <button key={item.id} className={view === item.id ? 'nav-item active' : 'nav-item'} onClick={() => setView(item.id)}>
              <span aria-hidden="true">{item.icon}</span>{item.label}
            </button>
          ))}
        </nav>
        <div className="sidebar-actions">
          <button className="btn primary" onClick={() => setTxModal('new')}>+ Novo lançamento</button>
          <button className="btn ghost" onClick={() => setTransferModal(true)}>⇄ Transferir</button>
        </div>
        <div className="user-box">
          <div className="avatar">{user.name.slice(0, 1).toUpperCase()}</div>
          <div className="user-meta"><strong>{user.name}</strong><small>{user.email}</small></div>
          <button className="btn subtle" onClick={logout}>Sair</button>
        </div>
      </aside>

      <main className="content">
        {notice && <p className="notice" role="status">{notice}</p>}
        {error && <p className="error banner" role="alert">{error} <button onClick={() => setError('')}>×</button></p>}

        {view === 'inicio' && dashboard && (
          <DashboardView
            dashboard={dashboard} month={month} setMonth={setMonth}
            onNewTx={() => setTxModal('new')} onTransfer={() => setTransferModal(true)}
            onSeeStatement={() => setView('extrato')}
          />
        )}
        {view === 'extrato' && (
          <StatementView accounts={accounts} categories={categories} refresh={refresh} flash={flash} fail={fail} onEdit={setTxModal} />
        )}
        {view === 'contas' && (
          <AccountsView accounts={accounts} refresh={refresh} flash={flash} fail={fail} />
        )}
        {view === 'categorias' && (
          <CategoriesView categories={categories} refresh={refresh} flash={flash} fail={fail} />
        )}
        {view === 'transferencias' && (
          <TransfersView accounts={accounts} refresh={refresh} flash={flash} fail={fail} onNew={() => setTransferModal(true)} />
        )}
      </main>

      {txModal && (
        <TransactionModal
          transaction={txModal === 'new' ? null : txModal}
          accounts={accounts} categories={categories}
          onClose={() => setTxModal(null)}
          onSaved={async (message) => { setTxModal(null); await refresh(); flash(message); }}
          fail={fail}
        />
      )}
      {transferModal && (
        <TransferModal
          accounts={accounts}
          onClose={() => setTransferModal(false)}
          onSaved={async (message) => { setTransferModal(false); await refresh(); flash(message); }}
          fail={fail}
        />
      )}
    </div>
  );
}

// ---------------------------------------------------------------------------
// Dashboard
// ---------------------------------------------------------------------------

function DashboardView({ dashboard, month, setMonth, onNewTx, onTransfer, onSeeStatement }: {
  dashboard: Dashboard; month: string; setMonth: (m: string) => void;
  onNewTx: () => void; onTransfer: () => void; onSeeStatement: () => void;
}) {
  const maxSeries = Math.max(1, ...dashboard.series.flatMap((s) => [s.incomeCents, s.expenseCents]));
  const maxCategory = Math.max(1, ...dashboard.expensesByCategory.map((c) => c.totalCents));
  const shiftMonth = (delta: number) => {
    const [year, m] = month.split('-').map(Number);
    const date = new Date(year, m - 1 + delta, 1);
    setMonth(`${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}`);
  };

  return (
    <>
      <header className="page-head">
        <div>
          <h2>Visão geral</h2>
          <p className="muted">Resumo de {monthLabel(month)}</p>
        </div>
        <div className="month-picker">
          <button className="btn subtle" onClick={() => shiftMonth(-1)} aria-label="Mês anterior">‹</button>
          <input type="month" value={month} onChange={(e) => e.target.value && setMonth(e.target.value)} />
          <button className="btn subtle" onClick={() => shiftMonth(1)} aria-label="Próximo mês">›</button>
        </div>
      </header>

      <section className="cards">
        <article className="card highlight">
          <span>Saldo total</span>
          <strong>{formatBRL(dashboard.totalBalanceCents)}</strong>
          <small>{dashboard.accounts.length} conta(s) ativa(s)</small>
        </article>
        <article className="card">
          <span>Receitas do mês</span>
          <strong className="positive">{formatBRL(dashboard.incomeCents)}</strong>
          <small>entradas sem contar transferências</small>
        </article>
        <article className="card">
          <span>Despesas do mês</span>
          <strong className="negative">{formatBRL(dashboard.expenseCents)}</strong>
          <small>saídas sem contar transferências</small>
        </article>
        <article className="card">
          <span>Resultado do mês</span>
          <strong className={dashboard.netCents >= 0 ? 'positive' : 'negative'}>{formatBRL(dashboard.netCents)}</strong>
          <small>{dashboard.netCents >= 0 ? 'sobrou dinheiro neste mês' : 'gastou mais do que entrou'}</small>
        </article>
      </section>

      <section className="grid-2">
        <article className="panel">
          <div className="panel-head"><h3>Suas contas</h3>
            <div className="row-actions">
              <button className="btn subtle" onClick={onNewTx}>+ Lançamento</button>
              <button className="btn subtle" onClick={onTransfer}>⇄ Transferir</button>
            </div>
          </div>
          {dashboard.accounts.length === 0 && <p className="muted">Nenhuma conta ainda. Crie a primeira na aba Contas.</p>}
          <ul className="account-list">
            {dashboard.accounts.map((account) => (
              <li key={account.id}>
                <span className="dot" style={{ background: account.color }} />
                <div><strong>{account.name}</strong><small>{ACCOUNT_TYPE_LABELS[account.type]}</small></div>
                <strong className={account.balanceCents < 0 ? 'negative' : ''}>{formatBRL(account.balanceCents)}</strong>
              </li>
            ))}
          </ul>
        </article>

        <article className="panel">
          <div className="panel-head"><h3>Últimos 6 meses</h3><small className="muted">receitas × despesas</small></div>
          <div className="chart" role="img" aria-label="Gráfico de receitas e despesas dos últimos seis meses">
            {dashboard.series.map((item) => (
              <div className="chart-col" key={item.month} title={`${item.label}: receitas ${formatBRL(item.incomeCents)}, despesas ${formatBRL(item.expenseCents)}`}>
                <div className="bars">
                  <span className="bar income" style={{ height: `${Math.max(3, (item.incomeCents / maxSeries) * 100)}%` }} />
                  <span className="bar expense" style={{ height: `${Math.max(3, (item.expenseCents / maxSeries) * 100)}%` }} />
                </div>
                <small>{item.label}</small>
              </div>
            ))}
          </div>
          <p className="legend"><span className="swatch income" /> Receitas <span className="swatch expense" /> Despesas</p>
        </article>
      </section>

      <section className="grid-2">
        <article className="panel">
          <div className="panel-head"><h3>Para onde foi o dinheiro</h3><small className="muted">maiores despesas do mês</small></div>
          {dashboard.expensesByCategory.length === 0 && <p className="muted">Nenhuma despesa neste mês.</p>}
          <ul className="category-bars">
            {dashboard.expensesByCategory.map((item, index) => (
              <li key={item.category?.id ?? index}>
                <div className="category-bar-head">
                  <span><span className="dot" style={{ background: item.category?.color ?? '#64748b' }} />{item.category?.name ?? 'Sem categoria'}</span>
                  <strong>{formatBRL(item.totalCents)}</strong>
                </div>
                <div className="track"><span style={{ width: `${(item.totalCents / maxCategory) * 100}%`, background: item.category?.color ?? '#64748b' }} /></div>
              </li>
            ))}
          </ul>
        </article>

        <article className="panel">
          <div className="panel-head"><h3>Movimentações recentes</h3>
            <button className="btn subtle" onClick={onSeeStatement}>Ver extrato</button>
          </div>
          {dashboard.recentTransactions.length === 0 && <p className="muted">Nada por aqui ainda. Faça o primeiro lançamento.</p>}
          <ul className="tx-list">
            {dashboard.recentTransactions.map((tx) => (
              <li key={tx.id}>
                <span className="dot" style={{ background: tx.category?.color ?? tx.account?.color ?? '#64748b' }} />
                <div><strong>{tx.description}</strong><small>{tx.account?.name} · {dateLabel(tx.date)}{tx.category ? ` · ${tx.category.name}` : ''}</small></div>
                <strong className={tx.type === 'INCOME' || tx.type === 'TRANSFER_IN' ? 'positive' : 'negative'}>{signedAmount(tx)}</strong>
              </li>
            ))}
          </ul>
        </article>
      </section>
    </>
  );
}

// ---------------------------------------------------------------------------
// Extrato
// ---------------------------------------------------------------------------

function StatementView({ accounts, categories, refresh, flash, fail, onEdit }: {
  accounts: Account[]; categories: Category[];
  refresh: () => Promise<void>; flash: (m: string) => void; fail: (e: unknown) => void;
  onEdit: (tx: Transaction) => void;
}) {
  const [items, setItems] = useState<Transaction[]>([]);
  const [page, setPage] = useState(1);
  const [totalPages, setTotalPages] = useState(1);
  const [total, setTotal] = useState(0);
  const [search, setSearch] = useState('');
  const [accountId, setAccountId] = useState('');
  const [categoryId, setCategoryId] = useState('');
  const [type, setType] = useState('');

  const load = useCallback(async () => {
    const result = await store.listTransactions({ search, accountId, categoryId, type, page, pageSize: 15 });
    setItems(result.items);
    setTotal(result.total);
    setTotalPages(result.totalPages);
  }, [search, accountId, categoryId, type, page]);

  useEffect(() => { void load().catch(fail); }, [load]); // eslint-disable-line react-hooks/exhaustive-deps

  async function remove(tx: Transaction) {
    const message = tx.transferId
      ? 'Excluir esta transferência? Os saldos das duas contas serão estornados.'
      : `Excluir "${tx.description}"? O saldo da conta será ajustado.`;
    if (!window.confirm(message)) return;
    try {
      await store.deleteTransaction(tx.id);
      await refresh();
      await load();
      flash('Lançamento excluído e saldo ajustado.');
    } catch (err) { fail(err); }
  }

  return (
    <>
      <header className="page-head">
        <div><h2>Extrato</h2><p className="muted">{total} lançamento(s) no total</p></div>
      </header>
      <section className="panel">
        <div className="filters">
          <input placeholder="Buscar pela descrição…" value={search} onChange={(e) => { setSearch(e.target.value); setPage(1); }} />
          <select value={accountId} onChange={(e) => { setAccountId(e.target.value); setPage(1); }}>
            <option value="">Todas as contas</option>
            {accounts.map((a) => <option key={a.id} value={a.id}>{a.name}</option>)}
          </select>
          <select value={categoryId} onChange={(e) => { setCategoryId(e.target.value); setPage(1); }}>
            <option value="">Todas as categorias</option>
            {categories.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}
          </select>
          <select value={type} onChange={(e) => { setType(e.target.value); setPage(1); }}>
            <option value="">Entradas e saídas</option>
            <option value="INCOME">Só receitas</option>
            <option value="EXPENSE">Só despesas</option>
            <option value="TRANSFER_IN">Transferências recebidas</option>
            <option value="TRANSFER_OUT">Transferências enviadas</option>
          </select>
        </div>
        {items.length === 0 && <p className="muted">Nenhum lançamento encontrado com esses filtros.</p>}
        <ul className="tx-list">
          {items.map((tx) => (
            <li key={tx.id}>
              <span className="dot" style={{ background: tx.category?.color ?? tx.account?.color ?? '#64748b' }} />
              <div>
                <strong>{tx.description}</strong>
                <small>{tx.account?.name} · {dateLabel(tx.date)}{tx.category ? ` · ${tx.category.name}` : ''}{tx.transferId ? ' · transferência' : ''}</small>
              </div>
              <strong className={tx.type === 'INCOME' || tx.type === 'TRANSFER_IN' ? 'positive' : 'negative'}>{signedAmount(tx)}</strong>
              <div className="row-actions">
                {!tx.transferId && <button className="btn subtle" onClick={() => onEdit(tx)}>Editar</button>}
                <button className="btn subtle danger" onClick={() => void remove(tx)}>Excluir</button>
              </div>
            </li>
          ))}
        </ul>
        <div className="pagination">
          <button className="btn subtle" disabled={page <= 1} onClick={() => setPage(page - 1)}>‹ Anterior</button>
          <span>Página {page} de {totalPages}</span>
          <button className="btn subtle" disabled={page >= totalPages} onClick={() => setPage(page + 1)}>Próxima ›</button>
        </div>
      </section>
    </>
  );
}

// ---------------------------------------------------------------------------
// Contas e categorias
// ---------------------------------------------------------------------------

function AccountsView({ accounts, refresh, flash, fail }: {
  accounts: Account[]; refresh: () => Promise<void>; flash: (m: string) => void; fail: (e: unknown) => void;
}) {
  const [name, setName] = useState('');
  const [type, setType] = useState<AccountType>('CHECKING');
  const [color, setColor] = useState(COLORS[0]);
  const [initial, setInitial] = useState('0,00');
  const [editing, setEditing] = useState<Account | null>(null);

  async function submit(event: FormEvent) {
    event.preventDefault();
    try {
      if (editing) {
        await store.updateAccount(editing.id, { name, type, color });
        flash('Conta atualizada.');
      } else {
        await store.createAccount({ name, type, color, initialBalanceCents: parseMoneyToCents(initial) });
        flash('Conta criada.');
      }
      setName(''); setInitial('0,00'); setEditing(null);
      await refresh();
    } catch (err) { fail(err); }
  }

  async function remove(account: Account) {
    if (!window.confirm(`Excluir ou arquivar a conta "${account.name}"? Contas com histórico são arquivadas e somem da lista.`)) return;
    try {
      await store.deleteAccount(account.id);
      await refresh();
      flash('Conta removida da lista.');
    } catch (err) { fail(err); }
  }

  return (
    <>
      <header className="page-head"><div><h2>Contas</h2><p className="muted">Corrente, reserva, carteira, cartão… cada uma com seu saldo.</p></div></header>
      <section className="grid-2">
        <article className="panel">
          <h3>{editing ? `Editar ${editing.name}` : 'Nova conta'}</h3>
          <form className="form" onSubmit={submit}>
            <label>Nome<input value={name} onChange={(e) => setName(e.target.value)} placeholder="Ex.: Conta corrente" required /></label>
            <label>Tipo
              <select value={type} onChange={(e) => setType(e.target.value as AccountType)}>
                {Object.entries(ACCOUNT_TYPE_LABELS).map(([value, label]) => <option key={value} value={value}>{label}</option>)}
              </select>
            </label>
            {!editing && <label>Saldo inicial (R$)<input inputMode="decimal" value={initial} onChange={(e) => setInitial(e.target.value)} /></label>}
            <div className="color-row" aria-label="Cor da conta">
              {COLORS.map((c) => (
                <button type="button" key={c} className={color === c ? 'swatch-btn selected' : 'swatch-btn'} style={{ background: c }} onClick={() => setColor(c)} aria-label={`Cor ${c}`} />
              ))}
            </div>
            <div className="row-actions">
              <button className="btn primary">{editing ? 'Salvar alterações' : 'Criar conta'}</button>
              {editing && <button type="button" className="btn ghost" onClick={() => { setEditing(null); setName(''); }}>Cancelar</button>}
            </div>
          </form>
        </article>
        <article className="panel">
          <h3>Suas contas</h3>
          {accounts.length === 0 && <p className="muted">Nenhuma conta ainda.</p>}
          <ul className="account-list">
            {accounts.map((account) => (
              <li key={account.id}>
                <span className="dot" style={{ background: account.color }} />
                <div><strong>{account.name}</strong><small>{ACCOUNT_TYPE_LABELS[account.type]}</small></div>
                <strong className={account.balanceCents < 0 ? 'negative' : ''}>{formatBRL(account.balanceCents)}</strong>
                <div className="row-actions">
                  <button className="btn subtle" onClick={() => { setEditing(account); setName(account.name); setType(account.type); setColor(account.color); }}>Editar</button>
                  <button className="btn subtle danger" onClick={() => void remove(account)}>Excluir</button>
                </div>
              </li>
            ))}
          </ul>
        </article>
      </section>
    </>
  );
}

function CategoriesView({ categories, refresh, flash, fail }: {
  categories: Category[]; refresh: () => Promise<void>; flash: (m: string) => void; fail: (e: unknown) => void;
}) {
  const [name, setName] = useState('');
  const [kind, setKind] = useState<CategoryKind>('EXPENSE');
  const [color, setColor] = useState(COLORS[3]);
  const [editing, setEditing] = useState<Category | null>(null);

  async function submit(event: FormEvent) {
    event.preventDefault();
    try {
      if (editing) {
        await store.updateCategory(editing.id, { name, color });
        flash('Categoria atualizada.');
      } else {
        await store.createCategory({ name, kind, color });
        flash('Categoria criada.');
      }
      setName(''); setEditing(null);
      await refresh();
    } catch (err) { fail(err); }
  }

  async function remove(category: Category) {
    if (!window.confirm(`Excluir a categoria "${category.name}"? Os lançamentos dela ficam sem categoria.`)) return;
    try {
      await store.deleteCategory(category.id);
      await refresh();
      flash('Categoria excluída.');
    } catch (err) { fail(err); }
  }

  const group = (title: string, list: Category[]) => (
    <article className="panel">
      <h3>{title}</h3>
      {list.length === 0 && <p className="muted">Nenhuma categoria aqui ainda.</p>}
      <ul className="account-list">
        {list.map((category) => (
          <li key={category.id}>
            <span className="dot" style={{ background: category.color }} />
            <div><strong>{category.name}</strong></div>
            <div className="row-actions">
              <button className="btn subtle" onClick={() => { setEditing(category); setName(category.name); setKind(category.kind); setColor(category.color); }}>Editar</button>
              <button className="btn subtle danger" onClick={() => void remove(category)}>Excluir</button>
            </div>
          </li>
        ))}
      </ul>
    </article>
  );

  return (
    <>
      <header className="page-head"><div><h2>Categorias</h2><p className="muted">Organize receitas e despesas do seu jeito.</p></div></header>
      <section className="panel form-panel">
        <h3>{editing ? `Editar ${editing.name}` : 'Nova categoria'}</h3>
        <form className="form inline" onSubmit={submit}>
          <label>Nome<input value={name} onChange={(e) => setName(e.target.value)} placeholder="Ex.: Mercado" required /></label>
          <label>Tipo
            <select value={kind} onChange={(e) => setKind(e.target.value as CategoryKind)} disabled={Boolean(editing)}>
              <option value="EXPENSE">Despesa</option>
              <option value="INCOME">Receita</option>
            </select>
          </label>
          <div className="color-row" aria-label="Cor da categoria">
            {COLORS.map((c) => (
              <button type="button" key={c} className={color === c ? 'swatch-btn selected' : 'swatch-btn'} style={{ background: c }} onClick={() => setColor(c)} aria-label={`Cor ${c}`} />
            ))}
          </div>
          <div className="row-actions">
            <button className="btn primary">{editing ? 'Salvar' : 'Criar categoria'}</button>
            {editing && <button type="button" className="btn ghost" onClick={() => { setEditing(null); setName(''); }}>Cancelar</button>}
          </div>
        </form>
      </section>
      <section className="grid-2">
        {group('Receitas', categories.filter((c) => c.kind === 'INCOME'))}
        {group('Despesas', categories.filter((c) => c.kind === 'EXPENSE'))}
      </section>
    </>
  );
}

// ---------------------------------------------------------------------------
// Transferências
// ---------------------------------------------------------------------------

function TransfersView({ accounts, refresh, flash, fail, onNew }: {
  accounts: Account[]; refresh: () => Promise<void>; flash: (m: string) => void; fail: (e: unknown) => void; onNew: () => void;
}) {
  const [transfers, setTransfers] = useState<Transfer[]>([]);
  const load = useCallback(async () => setTransfers(await store.listTransfers()), []);
  useEffect(() => { void load().catch(fail); }, [load]); // eslint-disable-line react-hooks/exhaustive-deps

  const accountName = (id: string, fallback?: { name: string }) =>
    fallback?.name ?? accounts.find((a) => a.id === id)?.name ?? 'Conta';

  async function remove(transfer: Transfer) {
    if (!window.confirm('Excluir esta transferência? Os saldos das duas contas serão estornados.')) return;
    try {
      await store.deleteTransfer(transfer.id);
      await refresh();
      await load();
      flash('Transferência excluída e saldos estornados.');
    } catch (err) { fail(err); }
  }

  return (
    <>
      <header className="page-head">
        <div><h2>Transferências</h2><p className="muted">Movimentações entre as suas contas, sem virar receita nem despesa.</p></div>
        <button className="btn primary" onClick={onNew}>⇄ Nova transferência</button>
      </header>
      <section className="panel">
        {transfers.length === 0 && <p className="muted">Nenhuma transferência ainda.</p>}
        <ul className="tx-list">
          {transfers.map((transfer) => (
            <li key={transfer.id}>
              <span className="transfer-icon" aria-hidden="true">⇄</span>
              <div>
                <strong>{transfer.description}</strong>
                <small>{accountName(transfer.fromAccountId, transfer.fromAccount)} → {accountName(transfer.toAccountId, transfer.toAccount)} · {dateLabel(transfer.date)}</small>
              </div>
              <strong>{formatBRL(transfer.amountCents)}</strong>
              <button className="btn subtle danger" onClick={() => void remove(transfer)}>Excluir</button>
            </li>
          ))}
        </ul>
      </section>
    </>
  );
}

// ---------------------------------------------------------------------------
// Modais de lançamento e transferência
// ---------------------------------------------------------------------------

function Modal({ title, onClose, children }: { title: string; onClose: () => void; children: React.ReactNode }) {
  return (
    <div className="modal-backdrop" role="dialog" aria-modal="true" aria-label={title}>
      <div className="modal">
        <div className="panel-head"><h3>{title}</h3><button className="btn subtle" onClick={onClose} aria-label="Fechar">×</button></div>
        {children}
      </div>
    </div>
  );
}

function TransactionModal({ transaction, accounts, categories, onClose, onSaved, fail }: {
  transaction: Transaction | null; accounts: Account[]; categories: Category[];
  onClose: () => void; onSaved: (message: string) => Promise<void>; fail: (e: unknown) => void;
}) {
  const [type, setType] = useState<'INCOME' | 'EXPENSE'>(transaction?.type === 'INCOME' ? 'INCOME' : 'EXPENSE');
  const [description, setDescription] = useState(transaction?.description ?? '');
  const [amount, setAmount] = useState(transaction ? centsToInput(transaction.amountCents) : '');
  const [accountId, setAccountId] = useState(transaction?.accountId ?? accounts[0]?.id ?? '');
  const [categoryId, setCategoryId] = useState(transaction?.categoryId ?? '');
  const [date, setDate] = useState(transaction ? transaction.date.slice(0, 10) : todayInput());
  const [busy, setBusy] = useState(false);

  const availableCategories = useMemo(() => categories.filter((c) => c.kind === type), [categories, type]);

  async function submit(event: FormEvent) {
    event.preventDefault();
    const amountCents = parseMoneyToCents(amount);
    if (amountCents <= 0) { fail(new Error('Informe um valor maior que zero.')); return; }
    if (!accountId) { fail(new Error('Crie uma conta antes de lançar.')); return; }
    setBusy(true);
    try {
      const payload = {
        accountId, categoryId: categoryId || null, type, amountCents,
        description, date: new Date(`${date}T12:00:00`).toISOString(),
      };
      if (transaction) await store.updateTransaction(transaction.id, payload);
      else await store.createTransaction(payload);
      await onSaved(transaction ? 'Lançamento atualizado.' : 'Lançamento registrado.');
    } catch (err) {
      fail(err);
    } finally {
      setBusy(false);
    }
  }

  return (
    <Modal title={transaction ? 'Editar lançamento' : 'Novo lançamento'} onClose={onClose}>
      <form className="form" onSubmit={submit}>
        <div className="segmented" role="group" aria-label="Tipo do lançamento">
          <button type="button" className={type === 'EXPENSE' ? 'active expense' : ''} onClick={() => { setType('EXPENSE'); setCategoryId(''); }}>Despesa</button>
          <button type="button" className={type === 'INCOME' ? 'active income' : ''} onClick={() => { setType('INCOME'); setCategoryId(''); }}>Receita</button>
        </div>
        <label>Descrição<input value={description} onChange={(e) => setDescription(e.target.value)} placeholder={type === 'EXPENSE' ? 'Ex.: Mercado' : 'Ex.: Salário'} required /></label>
        <label>Valor (R$)<input inputMode="decimal" value={amount} onChange={(e) => setAmount(e.target.value)} placeholder="0,00" required /></label>
        <label>Conta
          <select value={accountId} onChange={(e) => setAccountId(e.target.value)} required>
            {accounts.map((a) => <option key={a.id} value={a.id}>{a.name} · {formatBRL(a.balanceCents)}</option>)}
          </select>
        </label>
        <label>Categoria
          <select value={categoryId} onChange={(e) => setCategoryId(e.target.value)}>
            <option value="">Sem categoria</option>
            {availableCategories.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}
          </select>
        </label>
        <label>Data<input type="date" value={date} onChange={(e) => setDate(e.target.value)} required /></label>
        <button className="btn primary big" disabled={busy}>{busy ? 'Salvando…' : 'Salvar lançamento'}</button>
      </form>
    </Modal>
  );
}

function TransferModal({ accounts, onClose, onSaved, fail }: {
  accounts: Account[]; onClose: () => void;
  onSaved: (message: string) => Promise<void>; fail: (e: unknown) => void;
}) {
  const [fromAccountId, setFromAccountId] = useState(accounts[0]?.id ?? '');
  const [toAccountId, setToAccountId] = useState(accounts[1]?.id ?? '');
  const [amount, setAmount] = useState('');
  const [description, setDescription] = useState('');
  const [date, setDate] = useState(todayInput());
  const [busy, setBusy] = useState(false);
  // Uma chave por intenção de transferência: clique duplo ou retry de rede
  // reusa a mesma chave e o sistema devolve a transferência já feita.
  const idempotencyKey = useRef(`web-${Math.random().toString(36).slice(2)}-${Date.now().toString(36)}`);

  const from = accounts.find((a) => a.id === fromAccountId);

  async function submit(event: FormEvent) {
    event.preventDefault();
    const amountCents = parseMoneyToCents(amount);
    if (amountCents <= 0) { fail(new Error('Informe um valor maior que zero.')); return; }
    if (fromAccountId === toAccountId) { fail(new Error('Escolha contas diferentes para origem e destino.')); return; }
    setBusy(true);
    try {
      const result = await store.createTransfer({
        fromAccountId, toAccountId, amountCents,
        description: description || 'Transferência entre contas',
        date: new Date(`${date}T12:00:00`).toISOString(),
        idempotencyKey: idempotencyKey.current,
      });
      await onSaved(result.duplicated ? 'Esta transferência já tinha sido registrada.' : 'Transferência concluída.');
    } catch (err) {
      fail(err);
      setBusy(false);
    }
  }

  return (
    <Modal title="Transferir entre contas" onClose={onClose}>
      {accounts.length < 2 ? (
        <p className="muted">Você precisa de pelo menos duas contas para transferir. Crie outra na aba Contas.</p>
      ) : (
        <form className="form" onSubmit={submit}>
          <label>De qual conta sai
            <select value={fromAccountId} onChange={(e) => setFromAccountId(e.target.value)} required>
              {accounts.map((a) => <option key={a.id} value={a.id}>{a.name} · {formatBRL(a.balanceCents)}</option>)}
            </select>
          </label>
          <label>Para qual conta vai
            <select value={toAccountId} onChange={(e) => setToAccountId(e.target.value)} required>
              {accounts.map((a) => <option key={a.id} value={a.id}>{a.name} · {formatBRL(a.balanceCents)}</option>)}
            </select>
          </label>
          <label>Valor (R$)<input inputMode="decimal" value={amount} onChange={(e) => setAmount(e.target.value)} placeholder="0,00" required /></label>
          {from && <small className="muted">Saldo disponível em {from.name}: {formatBRL(from.balanceCents)}</small>}
          <label>Descrição (opcional)<input value={description} onChange={(e) => setDescription(e.target.value)} placeholder="Ex.: Guardar na reserva" /></label>
          <label>Data<input type="date" value={date} onChange={(e) => setDate(e.target.value)} required /></label>
          <button className="btn primary big" disabled={busy}>{busy ? 'Transferindo…' : 'Confirmar transferência'}</button>
        </form>
      )}
    </Modal>
  );
}
