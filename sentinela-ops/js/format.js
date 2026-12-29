// Funções puras de formatação/ordenação (sem DOM, sem rede) — testadas em
// tests/test_front_format.mjs. Português primeiro, linguagem simples.

export const WINDOWS = ["1h", "6h", "24h", "7d"];
export const WINDOW_SECONDS = { "1h": 3600, "6h": 21600, "24h": 86400, "7d": 604800, "30d": 2592000 };

export function windowLabel(window) {
  return { "1h": "1 hora", "6h": "6 horas", "24h": "24 horas", "7d": "7 dias", "30d": "30 dias" }[window] || window;
}

const STATE_META = {
  up: { label: "OPERACIONAL", icon: "●", className: "state-up" },
  degraded: { label: "INSTÁVEL", icon: "◐", className: "state-degraded" },
  down: { label: "FORA DO AR", icon: "✖", className: "state-down" },
  paused: { label: "PAUSADO", icon: "❚❚", className: "state-paused" },
  unknown: { label: "SEM DADOS", icon: "?", className: "state-unknown" },
};

export function stateMeta(state) {
  return STATE_META[state] || STATE_META.unknown;
}

export const SEVERITY_RANK = { down: 0, degraded: 1, unknown: 2, up: 3, paused: 4 };

export function parseTime(value) {
  if (value == null) return null;
  const t = typeof value === "number" ? value : Date.parse(value);
  return Number.isFinite(t) ? t : null;
}

/** "há 20 s", "há 12 min", "há 3 h", "há 2 d"; futuro vira "em 40 s". */
export function formatAgo(iso, now = Date.now()) {
  const t = parseTime(iso);
  if (t == null) return "—";
  const diff = Math.round((now - t) / 1000);
  if (diff >= 0 && diff < 5) return "agora há pouco";
  if (diff < 0) return `em ${formatDuration(-diff)}`;
  return `há ${formatDuration(diff)}`;
}

/** Duração curta: "45 s", "12 min", "3 h 12 min", "2 d 3 h". */
export function formatDuration(seconds) {
  if (seconds == null || !Number.isFinite(seconds)) return "—";
  const s = Math.max(0, Math.round(seconds));
  if (s < 60) return `${s} s`;
  const min = Math.floor(s / 60);
  if (min < 60) return `${min} min`;
  const h = Math.floor(min / 60);
  const restMin = min % 60;
  if (h < 24) return restMin ? `${h} h ${restMin} min` : `${h} h`;
  const d = Math.floor(h / 24);
  const restH = h % 24;
  return restH ? `${d} d ${restH} h` : `${d} d`;
}

export function durationSince(iso, now = Date.now()) {
  const t = parseTime(iso);
  if (t == null) return null;
  return Math.max(0, Math.round((now - t) / 1000));
}

/** Latência: "420 ms" abaixo de 1 s; "4,1 s" acima (vírgula pt-BR). */
export function formatLatency(ms) {
  if (ms == null || !Number.isFinite(ms)) return "—";
  if (ms < 1000) return `${Math.round(ms)} ms`;
  const s = ms / 1000;
  const txt = s >= 10 ? s.toFixed(0) : s.toFixed(1).replace(".", ",").replace(",0", "");
  return `${txt} s`;
}

export function formatPercent(value, digits = 1) {
  if (value == null || !Number.isFinite(value)) return "—";
  return `${value.toFixed(digits).replace(".", ",")}%`;
}

export function formatDays(days) {
  if (days == null || !Number.isFinite(days)) return "—";
  if (days < 0) return "vencido";
  if (days === 0) return "vence hoje";
  return days === 1 ? "1 dia" : `${days} dias`;
}

/** Nível visual do certificado: âmbar no limiar de aviso, vermelho ≤ 7 dias. */
export function certLevel(days, warnDays = 21) {
  if (days == null || !Number.isFinite(days)) return "none";
  if (days <= 7) return "bad";
  if (days <= warnDays) return "warn";
  return "ok";
}

const OUTCOME_LABELS = {
  ok: "OK",
  slow: "Lento",
  http_error: "Erro HTTP",
  timeout: "Timeout",
  dns_error: "Erro de DNS",
  tls_error: "Erro de TLS/certificado",
  connect_error: "Erro de conexão",
  blocked: "Bloqueado (anti-SSRF)",
};

export function outcomeLabel(outcome, httpStatus = null) {
  if (outcome === "http_error" && httpStatus) return `HTTP ${httpStatus}`;
  return OUTCOME_LABELS[outcome] || outcome || "—";
}

export function outcomeClass(outcome) {
  if (outcome === "ok") return "outcome-ok";
  if (outcome === "slow") return "outcome-slow";
  if (outcome === "blocked") return "outcome-blocked";
  return "outcome-fail";
}

export function formatDateTime(iso) {
  const t = parseTime(iso);
  if (t == null) return "—";
  return new Intl.DateTimeFormat("pt-BR", {
    day: "2-digit", month: "2-digit", hour: "2-digit", minute: "2-digit",
  }).format(new Date(t));
}

export function formatClock(iso) {
  const t = parseTime(iso);
  if (t == null) return "—";
  return new Intl.DateTimeFormat("pt-BR", {
    hour: "2-digit", minute: "2-digit", second: "2-digit",
  }).format(new Date(t));
}

/** Motivo do estado com o tempo fora do ar, ex.: "HTTP 502 · fora há 12 min". */
export function reasonText(row, now = Date.now()) {
  const base = (row.reason || "").replace(/\s*·\s*incidente aberto$/, "");
  if (row.state === "down" && row.open_incident?.opened_at) {
    const dur = durationSince(row.open_incident.opened_at, now);
    if (dur != null) return base ? `${base} · fora há ${formatDuration(dur)}` : `fora há ${formatDuration(dur)}`;
  }
  return base;
}

function compareNullable(a, b, dir) {
  if (a == null && b == null) return 0;
  if (a == null) return 1; // sem dado vai para o fim, em qualquer direção
  if (b == null) return -1;
  return (a - b) * dir;
}

/**
 * Ordena monitores. Padrão ("severity"): fora → instável → sem dados →
 * no ar → pausado, desempate por nome. Colunas: name/latency/uptime/cert.
 */
export function sortMonitors(rows, key = "severity", dir = 1) {
  const out = [...rows];
  const byName = (a, b) => a.name.localeCompare(b.name, "pt-BR");
  if (key === "name") out.sort((a, b) => byName(a, b) * dir);
  else if (key === "latency") out.sort((a, b) => compareNullable(a.latency_ms, b.latency_ms, dir) || byName(a, b));
  else if (key === "uptime") out.sort((a, b) => compareNullable(a.uptime_percent, b.uptime_percent, dir) || byName(a, b));
  else if (key === "cert") out.sort((a, b) => compareNullable(a.cert_days_remaining, b.cert_days_remaining, dir) || byName(a, b));
  else out.sort((a, b) =>
    (SEVERITY_RANK[a.state] ?? 9) - (SEVERITY_RANK[b.state] ?? 9) || byName(a, b));
  return out;
}

export function filterMonitors(rows, { state = null, q = "" } = {}) {
  const needle = q.trim().toLowerCase();
  return rows.filter((r) => {
    if (state && r.state !== state) return false;
    if (!needle) return true;
    return [r.name, r.host, r.group_name].some(
      (v) => (v || "").toLowerCase().includes(needle));
  });
}

/** Resumo acessível da série de latência (aria-label do gráfico). */
export function seriesSummary(points, window) {
  const values = (points || []).map((p) => p.latency_ms).filter((v) => v != null);
  if (!values.length) return `Sem dados de latência nas últimas ${windowLabel(window)}.`;
  const min = Math.min(...values);
  const max = Math.max(...values);
  const fails = (points || []).filter((p) =>
    p.outcome && !["ok", "slow", "blocked"].includes(p.outcome)).length;
  const failTxt = fails ? `, com ${fails} checagem(ns) com falha` : ", sem falhas registradas";
  return `Latência entre ${formatLatency(min)} e ${formatLatency(max)} nas últimas ${windowLabel(window)}${failTxt}.`;
}

export function escapeHtml(value) {
  return String(value ?? "")
    .replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;").replaceAll("'", "&#39;");
}
