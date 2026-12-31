// Tabela de monitores estilo Grafana (§8.3): uma linha por monitor,
// ordenada por gravidade. Estado = cor + ícone + texto + motivo;
// host (não a URL completa); sparkline + latência; uptime; certificado;
// última checagem. Linha inteira clicável; o nome é link de verdade
// (teclado: Tab até o nome, Enter abre).
import { el, statePill, panel, emptyState } from "./ui.js";
import { drawSparkline } from "../charts.js";
import {
  formatLatency, formatPercent, formatDays, formatAgo, reasonText,
  certLevel, sortMonitors, filterMonitors,
} from "../format.js";

const FILTERS = [
  { key: null, label: "Todos" },
  { key: "down", label: "Fora do ar" },
  { key: "degraded", label: "Instáveis" },
  { key: "up", label: "No ar" },
  { key: "paused", label: "Pausados" },
];

export function monitorTable(ctx, rows, state, onStateChange) {
  // state: {filter, q, sortKey, sortDir} — vive na view, sobrevive ao refresh.
  const search = el("input", {
    class: "input search-input", type: "search", placeholder: "Buscar por nome, host ou grupo…",
    "aria-label": "Buscar monitor por nome, host ou grupo", value: state.q,
  });
  search.addEventListener("input", () => {
    state.q = search.value;
    renderBody();
  });

  const chips = el("div", { class: "chips", role: "group", "aria-label": "Filtrar por estado" },
    FILTERS.map((f) => el("button", {
      class: "chip", type: "button",
      "aria-pressed": String(state.filter === f.key),
      dataset: { filter: f.key || "" },
      onclick: () => { state.filter = f.key; syncChips(); onStateChange?.(); renderBody(); },
    }, f.label)));
  const syncChips = () => {
    for (const chip of chips.querySelectorAll(".chip")) {
      chip.setAttribute("aria-pressed", String((chip.dataset.filter || null) === state.filter));
    }
  };

  const { section, body } = panel("Monitores", {
    headerExtra: el("div", { class: "topbar-group" }, [search, chips]),
    flush: true,
  });

  let cleanups = [];
  const destroy = () => { cleanups.forEach((fn) => fn()); cleanups = []; };

  function sortHeader(label, key) {
    const active = state.sortKey === key;
    const arrow = active ? (state.sortDir === 1 ? " ↑" : " ↓") : "";
    return el("th", { scope: "col", "aria-sort": active ? (state.sortDir === 1 ? "ascending" : "descending") : null },
      el("button", {
        class: "sort-btn", type: "button", dataset: { sortKey: key },
        title: `Ordenar por ${label.toLowerCase()}`,
        onclick: () => {
          if (state.sortKey === key) state.sortDir *= -1;
          else { state.sortKey = key; state.sortDir = 1; }
          renderBody();
        },
      }, `${label}${arrow}`));
  }

  function rowEl(row) {
    const detailHref = `#/monitor/${row.id}?janela=${ctx.window}`;
    const spark = el("canvas", {
      class: "sparkline", role: "img",
      "aria-label": `Latência recente de ${row.name}: ${formatLatency(row.latency_ms)}`,
    });
    const certCls = certLevel(row.cert_days_remaining, row.cert_warn_days ?? 21);
    const uptime = row.uptime_percent;
    const barCls = uptime == null ? "" : uptime >= 99 ? "" : uptime >= 95 ? "bar-warn" : "bar-bad";
    const bar = el("div", { class: "uptime-bar", "aria-hidden": "true" },
      el("span", { class: barCls }));
    if (uptime != null) bar.firstChild.style.setProperty("--w", `${Math.min(100, uptime)}%`);

    const tr = el("tr", { class: `row-link row-${row.state || "unknown"}` }, [
      el("td", { class: "col-state" }, [
        statePill(row.state),
        el("div", { class: "state-reason" }, reasonText(row)),
      ]),
      el("td", { class: "col-monitor" }, [
        el("a", { class: "monitor-name", href: detailHref }, row.name),
        row.group_name ? el("span", { class: "group-tag" }, row.group_name) : null,
        el("div", { class: "monitor-host" }, row.host || "—"),
      ]),
      el("td", { class: "col-latency" },
        el("div", { class: "latency-cell" }, [
          spark,
          el("span", { class: "latency-value" }, formatLatency(row.latency_ms)),
        ])),
      el("td", { class: "col-uptime" }, [
        el("span", { class: "cell-label" }, "Uptime"),
        el("span", {}, formatPercent(uptime)),
        bar,
      ]),
      el("td", { class: "col-cert" }, [
        el("span", { class: "cell-label" }, "Cert."),
        el("span", {
          class: certCls === "bad" ? "cert-bad" : certCls === "warn" ? "cert-warn" : "",
          title: row.cert_days_remaining != null
            ? `Certificado vence em ${formatDays(row.cert_days_remaining)}` : "Sem certificado (http ou pausado)",
        }, row.cert_days_remaining != null
          ? `${row.cert_days_remaining} d${certCls !== "ok" && certCls !== "none" ? " ⚠" : ""}` : "—"),
      ]),
      el("td", { class: "col-checked muted nowrap" }, [
        el("span", { class: "cell-label" }, "Checagem"),
        row.state === "paused" ? "—" : formatAgo(row.last_checked_at),
      ]),
    ]);
    tr.addEventListener("click", (event) => {
      if (event.target.closest("a, button")) return;
      location.hash = detailHref;
    });
    cleanups.push(drawSparkline(spark, row.sparkline || [], row.state));
    return tr;
  }

  function renderBody() {
    const sortFocused = document.activeElement?.dataset?.sortKey;
    destroy();
    const visible = sortMonitors(
      filterMonitors(rows, { state: state.filter, q: state.q }),
      state.sortKey, state.sortDir);
    if (!rows.length) {
      body.replaceChildren(emptyState(
        "Nenhum monitor ainda",
        ctx.mode === "demo"
          ? "Somente leitura nesta página: cadastro e ações ficam desativados aqui."
          : "Cadastre o primeiro cliente — só nome e URL — ou importe a lista de uma vez.",
        ctx.writeEnabled
          ? el("button", { class: "btn btn-primary", type: "button", onclick: () => ctx.openNewMonitor() }, "+ Novo cliente")
          : null,
      ));
      return;
    }
    if (!visible.length) {
      body.replaceChildren(el("div", { class: "empty-line" },
        "Nenhum monitor combina com a busca/filtro. Limpe a busca para ver todos."));
      return;
    }
    const table = el("table", { class: "data" }, [
      el("caption", { class: "sr-only" },
        "Monitores ordenados por gravidade: fora do ar primeiro, depois instáveis, no ar e pausados."),
      el("thead", {}, el("tr", {}, [
        el("th", { scope: "col" }, "Estado"),
        sortHeader("Monitor", "name"),
        sortHeader("Latência", "latency"),
        sortHeader("Uptime", "uptime"),
        sortHeader("Certificado", "cert"),
        el("th", { scope: "col" }, "Última checagem"),
      ])),
      el("tbody", {}, visible.map(rowEl)),
    ]);
    body.replaceChildren(el("div", { class: "table-wrap" }, table));
    if (sortFocused) {
      body.querySelector(`[data-sort-key="${sortFocused}"]`)?.focus();
    }
  }

  renderBody();
  return { element: section, refresh: renderBody, syncChips, destroy };
}
