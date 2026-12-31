// datasource.js — a costura entre o front e os dados (arquitetura §10.1).
// As views só falam com esta interface; nunca com fetch direto.
//   ApiDataSource  -> /api/v1 (sistema real, com ETag e token da aba)
//   DemoDataSource -> demo-data.json (GitHub Pages, mesmo schema da API,
//                     somente leitura, só dados fictícios *.exemplo.invalid)
// É isso que faz a demo ser o MESMO front, sem duplicar código.

export class DataError extends Error {
  constructor(code, message, status = 0) {
    super(message);
    this.code = code;
    this.status = status;
  }
}

const READ_ONLY = () => new DataError(
  "demo_read_only",
  "Somente leitura nesta página: cadastro e ações ficam desativados aqui.",
  403,
);

function tokenFromSession() {
  try {
    return globalThis.sessionStorage?.getItem("sentinela_token") || "";
  } catch {
    return "";
  }
}

export class ApiDataSource {
  constructor({ fetchImpl = globalThis.fetch?.bind(globalThis), getToken = tokenFromSession, base = "" } = {}) {
    this.mode = "api";
    this._fetch = fetchImpl;
    this._getToken = getToken;
    this._base = base;
    this._etagCache = new Map(); // url -> {etag, data}
  }

  async _request(path, { method = "GET", body = null } = {}) {
    const url = `${this._base}${path}`;
    const headers = {};
    const token = this._getToken();
    if (token) headers["X-Admin-Token"] = token;
    if (body != null) headers["Content-Type"] = "application/json";
    const cached = method === "GET" ? this._etagCache.get(url) : null;
    if (cached) headers["If-None-Match"] = cached.etag;

    let res;
    try {
      res = await this._fetch(url, {
        method,
        headers,
        body: body != null ? JSON.stringify(body) : undefined,
      });
    } catch {
      throw new DataError("network_error",
        "Não consegui falar com o servidor. Ele está rodando? Tente atualizar.");
    }
    if (res.status === 304 && cached) return cached.data; // nada mudou
    let payload = null;
    try { payload = await res.json(); } catch { /* corpo vazio/não-JSON */ }
    if (!res.ok) {
      const err = payload?.error || {};
      throw new DataError(err.code || "internal_error",
        err.message || `Erro ${res.status} ao falar com o servidor.`, res.status);
    }
    const etag = res.headers?.get?.("ETag");
    if (method === "GET" && etag) this._etagCache.set(url, { etag, data: payload });
    return payload;
  }

  getHealth() { return this._request("api/v1/health"); }
  getSummary(window) { return this._request(`api/v1/summary?window=${window}`); }

  listMonitors(window, { state = null, q = "" } = {}) {
    const params = new URLSearchParams({ window });
    if (state) params.set("state", state);
    if (q) params.set("q", q);
    return this._request(`api/v1/monitors?${params}`);
  }

  getMonitor(id, window) { return this._request(`api/v1/monitors/${id}?window=${window}`); }
  getSeries(id, window) { return this._request(`api/v1/monitors/${id}/series?window=${window}`); }

  listChecks(id, cursor = null, limit = 20) {
    const params = new URLSearchParams({ limit: String(limit) });
    if (cursor != null) params.set("cursor", String(cursor));
    return this._request(`api/v1/monitors/${id}/checks?${params}`);
  }

  listIncidents({ status = null, monitorId = null, limit = 50, cursor = null } = {}) {
    const params = new URLSearchParams({ limit: String(limit) });
    if (status) params.set("status", status);
    if (monitorId != null) params.set("monitor_id", String(monitorId));
    if (cursor != null) params.set("cursor", String(cursor));
    return this._request(`api/v1/incidents?${params}`);
  }

  createMonitor(data) { return this._request("api/v1/monitors", { method: "POST", body: data }); }
  // Cadastro rápido: só nome do cliente + URL (padrões no servidor).
  createClientQuick({ name, url }) {
    return this._request("api/v1/monitors/quick", { method: "POST", body: { name, url } });
  }
  // Importação em massa: prévia não grava; importar revalida no servidor.
  previewImport(text) {
    return this._request("api/v1/monitors/import", { method: "POST", body: { text, dry_run: true } });
  }
  importMonitors(text) {
    return this._request("api/v1/monitors/import", { method: "POST", body: { text, dry_run: false } });
  }
  updateMonitor(id, data) { return this._request(`api/v1/monitors/${id}`, { method: "PATCH", body: data }); }
  deleteMonitor(id) { return this._request(`api/v1/monitors/${id}`, { method: "DELETE" }); }
  checkNow(id) { return this._request(`api/v1/monitors/${id}/check`, { method: "POST", body: {} }); }
  ackIncident(id) { return this._request(`api/v1/incidents/${id}/ack`, { method: "POST", body: {} }); }
  addNote(id, note) { return this._request(`api/v1/incidents/${id}/notes`, { method: "POST", body: { note } }); }
}

// ---------------------------------------------------------------------------
// Demo: lê demo-data.json UMA vez e responde no mesmo schema da API.
//
// Formato esperado do arquivo (gerado pelo build, nunca editado à mão):
// {
//   "health":    { ... }                                   // opcional
//   "summary":   { "24h": {...}, ... }  ou um objeto só    // opcional*
//   "monitors":  { "24h": [linha...], ... } ou [linha...]  // obrigatório
//   "details":   { "1": {...}, "1:24h": {...} }            // opcional*
//   "series":    { "1": {...}, "1:24h": {...} }            // opcional*
//   "checks":    { "1": { "items": [...] } ou [...] }      // opcional
//   "incidents": [ {...} ]                                 // opcional
// }
// * Sem summary/details/series, a DemoDataSource deriva da linha do monitor
//   (contadores, sparkline) para a tela nunca ficar vazia por falta de chave.
// Horários podem vir como ISO-8601 OU como número = deslocamento em segundos
// em relação à abertura da página (negativo = passado) nos campos *_at, at,
// from e until — assim a demo nunca parece velha (arquitetura §10.2).
// ---------------------------------------------------------------------------

const TIME_KEYS = new Set(["at", "from", "until"]);

function materialize(value, baseMs) {
  if (Array.isArray(value)) return value.map((v) => materialize(v, baseMs));
  if (value && typeof value === "object") {
    const out = {};
    for (const [key, v] of Object.entries(value)) {
      if (typeof v === "number" && (TIME_KEYS.has(key) || key.endsWith("_at"))) {
        out[key] = new Date(baseMs + v * 1000).toISOString();
      } else {
        out[key] = materialize(v, baseMs);
      }
    }
    return out;
  }
  return value;
}

function byWindowOrValue(container, window) {
  if (container == null) return null;
  if (Array.isArray(container)) return container;
  if (typeof container === "object") {
    if (container[window] !== undefined) return container[window];
    // Objeto único (ex.: um summary só) vale para qualquer janela.
    const looksLikeWindowMap = Object.keys(container).every((k) => /^\d+[hd]$/.test(k));
    return looksLikeWindowMap ? null : container;
  }
  return null;
}

function byIdOrIdWindow(container, id, window) {
  if (!container || typeof container !== "object") return null;
  return container[`${id}:${window}`] ?? container[String(id)] ?? container[id] ?? null;
}

export class DemoDataSource {
  constructor({ fetchImpl = globalThis.fetch?.bind(globalThis), dataUrl = "demo-data.json", now = () => Date.now() } = {}) {
    this.mode = "demo";
    this._fetch = fetchImpl;
    this._dataUrl = dataUrl;
    this._now = now;
    this._loadedAt = null;
    this._data = null;
    this._loading = null;
  }

  async _load() {
    if (this._data) return this._data;
    if (!this._loading) {
      this._loading = (async () => {
        let res;
        try {
          res = await this._fetch(this._dataUrl);
        } catch {
          throw new DataError("network_error", "Não consegui carregar os dados desta página.");
        }
        if (!res.ok) throw new DataError("not_found", "Dados desta página não encontrados.", res.status);
        const raw = await res.json();
        this._loadedAt = this._now();
        this._data = materialize(raw, this._loadedAt);
        return this._data;
      })();
    }
    return this._loading;
  }

  // Tick fictício determinístico (§10.2): a latência de quem está no ar
  // oscila um pouco a cada 15 s; quem está fora continua fora. Nada de
  // fingir escrita — é só a página respirando.
  _tickFactor(id) {
    if (!this._loadedAt) return 1;
    const tick = Math.floor((this._now() - this._loadedAt) / 15000);
    if (tick <= 0) return 1;
    return 1 + 0.04 * Math.sin(tick * 1.7 + Number(id || 0) * 2.3);
  }

  _withTick(row) {
    if (!row || row.latency_ms == null || row.state === "down" || row.state === "paused") return row;
    const factor = this._tickFactor(row.id);
    if (factor === 1) return row;
    const copy = { ...row, latency_ms: Math.round(row.latency_ms * factor) };
    if (Array.isArray(row.sparkline) && row.sparkline.length) {
      copy.sparkline = row.sparkline.map((p, i) =>
        i === row.sparkline.length - 1 && p.latency_ms != null
          ? { ...p, latency_ms: Math.round(p.latency_ms * factor) } : p);
    }
    return copy;
  }

  async _monitorRows(window) {
    const data = await this._load();
    const rows = byWindowOrValue(data.monitors, window) || [];
    return rows.map((r) => this._withTick(r));
  }

  async getHealth() {
    const data = await this._load();
    return data.health || {
      status: "ok", profile: "demo", version: "demo", time: new Date(this._now()).toISOString(),
      write_enabled: false, read_token_required: false, allow_private_targets: false,
    };
  }

  async getSummary(window) {
    const data = await this._load();
    const summary = byWindowOrValue(data.summary ?? data.summaries ?? data.summary_by_window, window);
    if (summary) return summary;
    const rows = await this._monitorRows(window);
    const counts = { up: 0, degraded: 0, down: 0, paused: 0, unknown: 0 };
    const expiring = [];
    let uptimeSum = 0, uptimeCount = 0;
    for (const r of rows) {
      if (counts[r.state] !== undefined) counts[r.state] += 1;
      if (r.cert_days_remaining != null && r.enabled !== false &&
          r.cert_days_remaining <= (r.cert_warn_days ?? 21)) expiring.push(r.cert_days_remaining);
      if (r.uptime_percent != null) { uptimeSum += r.uptime_percent; uptimeCount += 1; }
    }
    const incidents = data.incidents || [];
    return {
      window, total: rows.length, counts,
      open_incidents: incidents.filter((i) => i.status === "open").length,
      availability_percent: uptimeCount ? Math.round((uptimeSum / uptimeCount) * 100) / 100 : null,
      certificates: {
        expiring: expiring.length,
        min_days_remaining: expiring.length ? Math.min(...expiring) : null,
      },
    };
  }

  async listMonitors(window, { state = null, q = "" } = {}) {
    const rows = await this._monitorRows(window);
    const needle = q.trim().toLowerCase();
    return rows.filter((r) =>
      (!state || r.state === state) &&
      (!needle || [r.name, r.host, r.group_name].some((v) => (v || "").toLowerCase().includes(needle))));
  }

  async getMonitor(id, window) {
    const data = await this._load();
    const detail = byIdOrIdWindow(data.details ?? data.monitor_details, id, window);
    if (detail) return this._withTick(detail);
    const row = (await this._monitorRows(window)).find((r) => String(r.id) === String(id));
    if (!row) throw new DataError("not_found", "Monitor não encontrado.", 404);
    return {
      ...row,
      config: row.config || {
        interval_seconds: 60, timeout_seconds: 10, expected_status_min: 200,
        expected_status_max: 399, slow_threshold_ms: 3000, fail_threshold: 3,
        recover_threshold: 2, cert_warn_days: row.cert_warn_days ?? 21,
      },
      stats: row.stats || {
        latency_ms: row.latency_ms, uptime_percent: row.uptime_percent, window,
        cert_days_remaining: row.cert_days_remaining, cert_expires_at: row.cert_expires_at,
        cert_issuer: row.cert_issuer, last_checked_at: row.last_checked_at,
        next_check_at: row.next_check_at,
        phases_ms: { dns_ms: null, connect_ms: null, tls_ms: null, ttfb_ms: null },
      },
    };
  }

  async getSeries(id, window) {
    const data = await this._load();
    const series = byIdOrIdWindow(data.series, id, window);
    if (series) return series;
    const row = (await this._monitorRows(window)).find((r) => String(r.id) === String(id));
    if (!row) throw new DataError("not_found", "Monitor não encontrado.", 404);
    return {
      window, monitor_id: row.id, slow_threshold_ms: 3000,
      points: (row.sparkline || []).map((p) => ({ ...p, latency_max_ms: p.latency_ms })),
      state_segments: [],
    };
  }

  async listChecks(id, cursor = null, limit = 20) {
    const data = await this._load();
    const raw = byIdOrIdWindow(data.checks, id, null);
    const all = Array.isArray(raw) ? raw : (raw?.items || []);
    const sorted = [...all].sort((a, b) => (b.id ?? 0) - (a.id ?? 0));
    const start = cursor == null ? 0 : sorted.findIndex((c) => c.id < cursor);
    const from = start === -1 ? sorted.length : start;
    const items = sorted.slice(from, from + limit);
    const hasMore = from + limit < sorted.length;
    return {
      items, limit, monitor_id: Number(id),
      next_cursor: hasMore && items.length ? items[items.length - 1].id : null,
    };
  }

  async listIncidents({ status = null, monitorId = null, limit = 50, cursor = null } = {}) {
    const data = await this._load();
    let rows = [...(data.incidents || [])].sort((a, b) => (b.id ?? 0) - (a.id ?? 0));
    if (status) rows = rows.filter((i) => i.status === status);
    if (monitorId != null) rows = rows.filter((i) => String(i.monitor_id) === String(monitorId));
    if (cursor != null) rows = rows.filter((i) => i.id < cursor);
    return rows.slice(0, limit);
  }

  async createMonitor() { throw READ_ONLY(); }
  async createClientQuick() { throw READ_ONLY(); }
  async previewImport() { throw READ_ONLY(); }
  async importMonitors() { throw READ_ONLY(); }
  async updateMonitor() { throw READ_ONLY(); }
  async deleteMonitor() { throw READ_ONLY(); }
  async checkNow() { throw READ_ONLY(); }
  async ackIncident() { throw READ_ONLY(); }
  async addNote() { throw READ_ONLY(); }
}

/** Escolhe a fonte pelo config.js gerado (app: "api"; Pages: "demo"). */
export function createDataSource(config = globalThis.SENTINELA_CONFIG || {}) {
  if (config.mode === "demo") {
    return new DemoDataSource({ dataUrl: config.demoDataUrl || "demo-data.json" });
  }
  return new ApiDataSource();
}
