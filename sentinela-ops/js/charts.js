// Gráficos em canvas próprio, sem biblioteca (arquitetura §2.1):
// sparkline da tabela, timeseries de latência com limiar + faixas de
// incidente e tooltip, e state timeline. Helpers puros são testados.

import { formatLatency, formatClock, formatDateTime, WINDOW_SECONDS } from "./format.js";

// Paleta vermelho/preto: linha neutra, alarme só no fora, verde só no ok.
const COLORS = {
  line: "#b8b8c0", warn: "#fbbf24", bad: "#ff2d2d", ok: "#4ade80",
  paused: "#9ca3af", unknown: "#9ca3af", grid: "#2a2a30", text: "#8e8e99",
  band: "rgba(255, 45, 45, 0.15)",
};
const STATE_COLORS = {
  up: COLORS.ok, degraded: COLORS.warn, down: COLORS.bad,
  paused: COLORS.paused, unknown: COLORS.unknown,
};

/** Teto "bonito" para o eixo Y (1/2/5 × 10^n). */
export function niceCeil(value) {
  if (!Number.isFinite(value) || value <= 0) return 100;
  const pow = 10 ** Math.floor(Math.log10(value));
  for (const step of [1, 2, 2.5, 5, 10]) {
    if (value <= step * pow) return step * pow;
  }
  return 10 * pow;
}

export function tickValues(max, count = 4) {
  const top = niceCeil(max);
  return Array.from({ length: count + 1 }, (_, i) => (top / count) * i);
}

/** Frações [0..1] de cada segmento de estado dentro da janela [start, end]. */
export function segmentFractions(segments, startMs, endMs) {
  if (!segments?.length || endMs <= startMs) return [];
  return segments.map((seg, i) => {
    const from = Date.parse(seg.from);
    let until = Date.parse(seg.until);
    // Segmento é contínuo: estende até o próximo (ou até o fim da janela).
    const next = segments[i + 1] ? Date.parse(segments[i + 1].from) : endMs;
    if (Number.isFinite(next) && next > until) until = next;
    const x0 = Math.min(1, Math.max(0, (from - startMs) / (endMs - startMs)));
    const x1 = Math.min(1, Math.max(x0, (until - startMs) / (endMs - startMs)));
    return { state: seg.state, x0, x1 };
  }).filter((s) => s.x1 > s.x0);
}

function setupCanvas(canvas) {
  const dpr = globalThis.devicePixelRatio || 1;
  const rect = canvas.getBoundingClientRect();
  const width = Math.max(10, Math.round(rect.width));
  const height = Math.max(10, Math.round(rect.height));
  canvas.width = width * dpr;
  canvas.height = height * dpr;
  const ctx = canvas.getContext("2d");
  ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
  return { ctx, width, height };
}

/** Redesenha quando o elemento muda de tamanho; devolve função de limpeza. */
function observeResize(canvas, draw) {
  draw();
  if (typeof ResizeObserver === "undefined") return () => {};
  let lastW = canvas.getBoundingClientRect().width;
  const ro = new ResizeObserver(() => {
    const w = canvas.getBoundingClientRect().width;
    if (Math.abs(w - lastW) > 2) { lastW = w; draw(); }
  });
  ro.observe(canvas);
  return () => ro.disconnect();
}

export function drawSparkline(canvas, points, state) {
  const values = (points || []).map((p) => p.latency_ms).filter((v) => v != null);
  const draw = () => {
    const { ctx, width, height } = setupCanvas(canvas);
    ctx.clearRect(0, 0, width, height);
    if (values.length < 2) {
      ctx.strokeStyle = COLORS.grid;
      ctx.setLineDash([3, 3]);
      ctx.beginPath();
      ctx.moveTo(0, height / 2); ctx.lineTo(width, height / 2);
      ctx.stroke();
      return;
    }
    const min = Math.min(...values);
    const max = Math.max(...values);
    const pad = (max - min) * 0.15 || max * 0.1 || 1;
    const lo = Math.max(0, min - pad);
    const hi = max + pad;
    const x = (i) => (i / ((points.length - 1) || 1)) * (width - 4) + 2;
    const y = (v) => height - 3 - ((v - lo) / (hi - lo)) * (height - 6);
    const color = STATE_COLORS[state] || COLORS.line;
    // Área suave + linha; buracos (latência nula) quebram a linha.
    ctx.beginPath();
    let started = false;
    points.forEach((p, i) => {
      if (p.latency_ms == null) { started = false; return; }
      if (!started) { ctx.moveTo(x(i), y(p.latency_ms)); started = true; }
      else ctx.lineTo(x(i), y(p.latency_ms));
    });
    ctx.strokeStyle = color;
    ctx.lineWidth = 1.6;
    ctx.lineJoin = "round";
    ctx.stroke();
    const lastIdx = points.map((p) => p.latency_ms).lastIndexOf(values[values.length - 1]);
    ctx.fillStyle = color;
    ctx.beginPath();
    ctx.arc(x(lastIdx), y(values[values.length - 1]), 2.4, 0, Math.PI * 2);
    ctx.fill();
  };
  return observeResize(canvas, draw);
}

/**
 * Timeseries de latência: linha da média, máximo discreto, limiar de
 * lentidão tracejado, faixas de incidente e tooltip (mouse + teclado).
 * Devolve limpeza (listeners + observer).
 */
export function drawLatencyChart(canvas, tooltip, { points, slowThresholdMs, incidents = [], window }) {
  const now = Date.now();
  const startMs = now - (WINDOW_SECONDS[window] || 86400) * 1000;
  const pts = (points || [])
    .map((p) => ({ ...p, t: Date.parse(p.at) }))
    .filter((p) => Number.isFinite(p.t))
    .sort((a, b) => a.t - b.t);
  let selected = -1;
  let geometry = null;

  const draw = () => {
    const { ctx, width, height } = setupCanvas(canvas);
    const m = { left: 52, right: 10, top: 12, bottom: 24 };
    const plotW = width - m.left - m.right;
    const plotH = height - m.top - m.bottom;
    const x = (t) => m.left + ((t - startMs) / (now - startMs)) * plotW;
    const values = pts.flatMap((p) => [p.latency_ms, p.latency_max_ms]).filter((v) => v != null);
    const maxV = Math.max(slowThresholdMs ? slowThresholdMs * 1.15 : 0, ...values, 100);
    const ticks = tickValues(maxV);
    const top = ticks[ticks.length - 1];
    const y = (v) => m.top + plotH - (v / top) * plotH;
    geometry = { m, plotW, plotH, x, y, top, width };
    ctx.clearRect(0, 0, width, height);
    ctx.font = "11px system-ui, sans-serif";

    // Faixas de incidente (atrás de tudo).
    for (const inc of incidents) {
      const from = Date.parse(inc.opened_at);
      const until = inc.recovered_at ? Date.parse(inc.recovered_at) : now;
      if (!Number.isFinite(from) || until < startMs || from > now) continue;
      ctx.fillStyle = COLORS.band;
      const x0 = Math.max(m.left, x(Math.max(from, startMs)));
      const x1 = Math.min(m.left + plotW, x(Math.min(until, now)));
      ctx.fillRect(x0, m.top, Math.max(2, x1 - x0), plotH);
    }

    // Grade + eixo Y.
    ctx.textAlign = "right";
    for (const tick of ticks) {
      ctx.strokeStyle = COLORS.grid;
      ctx.lineWidth = 1;
      ctx.beginPath();
      ctx.moveTo(m.left, y(tick)); ctx.lineTo(m.left + plotW, y(tick));
      ctx.stroke();
      ctx.fillStyle = COLORS.text;
      ctx.fillText(formatLatency(tick), m.left - 7, y(tick) + 4);
    }
    // Eixo X: 4 marcas de hora.
    ctx.textAlign = "center";
    for (let i = 0; i <= 3; i += 1) {
      const t = startMs + ((now - startMs) / 3) * i;
      const label = window === "7d" || window === "30d"
        ? formatDateTime(new Date(t).toISOString())
        : formatClock(new Date(t).toISOString()).slice(0, 5);
      ctx.fillStyle = COLORS.text;
      ctx.fillText(label, Math.min(Math.max(x(t), m.left + 18), m.left + plotW - 18), height - 7);
    }

    if (!pts.length || !values.length) {
      ctx.fillStyle = COLORS.text;
      ctx.textAlign = "center";
      ctx.font = "13px system-ui, sans-serif";
      ctx.fillText("Sem dados de latência nesta janela.", m.left + plotW / 2, m.top + plotH / 2);
      return;
    }

    // Máximo (discreto) quando difere da média — rollup horário.
    if (pts.some((p) => p.latency_max_ms != null && p.latency_max_ms !== p.latency_ms)) {
      ctx.beginPath();
      let started = false;
      for (const p of pts) {
        if (p.latency_max_ms == null) { started = false; continue; }
        if (!started) { ctx.moveTo(x(p.t), y(p.latency_max_ms)); started = true; }
        else ctx.lineTo(x(p.t), y(p.latency_max_ms));
      }
      ctx.strokeStyle = "rgba(225, 6, 0, 0.45)";
      ctx.lineWidth = 1;
      ctx.stroke();
    }

    // Série principal.
    ctx.beginPath();
    let started = false;
    for (const p of pts) {
      if (p.latency_ms == null) { started = false; continue; }
      if (!started) { ctx.moveTo(x(p.t), y(p.latency_ms)); started = true; }
      else ctx.lineTo(x(p.t), y(p.latency_ms));
    }
    ctx.strokeStyle = COLORS.line;
    ctx.lineWidth = 1.8;
    ctx.lineJoin = "round";
    ctx.stroke();

    // Pontos de falha em vermelho.
    for (const p of pts) {
      if (p.outcome && !["ok", "slow", "blocked"].includes(p.outcome) && p.latency_ms != null) {
        ctx.fillStyle = COLORS.bad;
        ctx.beginPath();
        ctx.arc(x(p.t), y(p.latency_ms), 3, 0, Math.PI * 2);
        ctx.fill();
      }
    }

    // Limiar de lentidão tracejado + rótulo.
    if (slowThresholdMs && slowThresholdMs <= top) {
      ctx.strokeStyle = COLORS.warn;
      ctx.setLineDash([5, 4]);
      ctx.lineWidth = 1.2;
      ctx.beginPath();
      ctx.moveTo(m.left, y(slowThresholdMs));
      ctx.lineTo(m.left + plotW, y(slowThresholdMs));
      ctx.stroke();
      ctx.setLineDash([]);
      ctx.fillStyle = COLORS.warn;
      ctx.textAlign = "left";
      ctx.fillText(`limiar de lentidão ${formatLatency(slowThresholdMs)}`,
        m.left + 6, y(slowThresholdMs) - 5);
    }

    // Ponto selecionado (tooltip/teclado).
    if (selected >= 0 && pts[selected]?.latency_ms != null) {
      const p = pts[selected];
      ctx.strokeStyle = COLORS.text;
      ctx.lineWidth = 1;
      ctx.beginPath();
      ctx.moveTo(x(p.t), m.top); ctx.lineTo(x(p.t), m.top + plotH);
      ctx.stroke();
      ctx.fillStyle = COLORS.line;
      ctx.beginPath();
      ctx.arc(x(p.t), y(p.latency_ms), 4, 0, Math.PI * 2);
      ctx.fill();
    }
  };

  const showTooltip = (idx) => {
    selected = idx;
    draw();
    const p = pts[idx];
    if (!p || !geometry) { tooltip.hidden = true; return; }
    const parts = [formatDateTime(p.at), formatLatency(p.latency_ms)];
    if (p.outcome) parts.push(p.http_status ? `HTTP ${p.http_status}` : p.outcome);
    if (p.fail_count) parts.push(`${p.fail_count} falha(s) na hora`);
    tooltip.textContent = parts.join(" · ");
    tooltip.hidden = false;
    const half = tooltip.offsetWidth / 2;
    tooltip.style.left = `${Math.min(Math.max(geometry.x(p.t), half), Math.max(half, geometry.width - half))}px`;
    tooltip.style.top = `${geometry.y(p.latency_ms ?? 0)}px`;
    canvas.setAttribute("aria-label",
      `Latência em ${formatDateTime(p.at)}: ${formatLatency(p.latency_ms)}. ` +
      "Use as setas esquerda e direita para navegar pelos pontos.");
  };
  const hideTooltip = () => { selected = -1; tooltip.hidden = true; draw(); };

  const onMove = (event) => {
    if (!geometry || !pts.length) return;
    const rect = canvas.getBoundingClientRect();
    const mx = event.clientX - rect.left;
    let best = -1, bestDist = Infinity;
    pts.forEach((p, i) => {
      if (p.latency_ms == null) return;
      const d = Math.abs(geometry.x(p.t) - mx);
      if (d < bestDist) { bestDist = d; best = i; }
    });
    if (best >= 0) showTooltip(best);
  };
  const onKey = (event) => {
    if (event.key !== "ArrowLeft" && event.key !== "ArrowRight") return;
    event.preventDefault();
    const usable = pts.map((p, i) => (p.latency_ms != null ? i : -1)).filter((i) => i >= 0);
    if (!usable.length) return;
    const pos = usable.indexOf(selected);
    const next = event.key === "ArrowRight"
      ? usable[Math.min(usable.length - 1, pos + 1)]
      : usable[Math.max(0, pos === -1 ? usable.length - 1 : pos - 1)];
    showTooltip(next);
  };

  canvas.addEventListener("mousemove", onMove);
  canvas.addEventListener("mouseleave", hideTooltip);
  canvas.addEventListener("keydown", onKey);
  canvas.addEventListener("blur", hideTooltip);
  const stopResize = observeResize(canvas, draw);
  return () => {
    canvas.removeEventListener("mousemove", onMove);
    canvas.removeEventListener("mouseleave", hideTooltip);
    canvas.removeEventListener("keydown", onKey);
    canvas.removeEventListener("blur", hideTooltip);
    stopResize();
  };
}

/** State timeline: faixa segmentada verde/âmbar/vermelho/cinza da janela. */
export function drawStateTimeline(canvas, segments, window) {
  const now = Date.now();
  const startMs = now - (WINDOW_SECONDS[window] || 86400) * 1000;
  const fractions = segmentFractions(segments, startMs, now);
  const draw = () => {
    const { ctx, width, height } = setupCanvas(canvas);
    ctx.clearRect(0, 0, width, height);
    const barH = Math.min(26, height - 18);
    ctx.fillStyle = "#26262b";
    ctx.fillRect(0, 2, width, barH);
    for (const seg of fractions) {
      ctx.fillStyle = STATE_COLORS[seg.state] || COLORS.unknown;
      const x0 = seg.x0 * width;
      ctx.fillRect(x0, 2, Math.max(1.5, (seg.x1 - seg.x0) * width - 0.5), barH);
    }
    ctx.font = "11px system-ui, sans-serif";
    ctx.fillStyle = COLORS.text;
    ctx.textAlign = "left";
    ctx.fillText(formatClock(new Date(startMs).toISOString()).slice(0, 5), 0, height - 2);
    ctx.textAlign = "right";
    ctx.fillText("agora", width, height - 2);
  };
  return observeResize(canvas, draw);
}
