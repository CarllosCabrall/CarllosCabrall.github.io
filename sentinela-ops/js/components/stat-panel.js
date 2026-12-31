// Stat panels da visão geral: um painel, uma pergunta (§8.3).
// Clicar num stat filtra a tabela (atalho, não obrigação).
import { el } from "./ui.js";
import { formatPercent, formatDays, windowLabel } from "../format.js";

function stat({ label, value, total = null, sub, tone = "", pressed = false, onClick = null, ariaLabel, filterKey = null }) {
  const children = [
    el("span", { class: "stat-label" }, label),
    el("span", { class: "stat-value" }, [
      String(value),
      total != null ? el("span", { class: "stat-total" }, ` / ${total}`) : null,
    ]),
    el("span", { class: "stat-sub" }, sub),
  ];
  const cls = `panel stat ${tone}`.trim();
  if (onClick) {
    return el("button", {
      class: cls, type: "button", "aria-pressed": String(pressed),
      "aria-label": ariaLabel, title: "Filtrar a tabela por este estado",
      dataset: filterKey ? { filter: filterKey } : null,
      onclick: onClick,
    }, children);
  }
  return el("section", { class: cls, "aria-label": ariaLabel }, children);
}

export function statPanels(summary, window, { activeFilter, onFilter }) {
  const counts = summary.counts || {};
  const up = counts.up || 0;
  const down = counts.down || 0;
  const degraded = counts.degraded || 0;
  const certs = summary.certificates || { expiring: 0, min_days_remaining: null };
  const avail = summary.availability_percent;

  return el("div", { class: "grid-stats", role: "group", "aria-label": "Resumo dos monitores" }, [
    stat({
      label: "No ar", value: up, total: summary.total,
      sub: avail != null
        ? `disponibilidade ${formatPercent(avail)} (${windowLabel(window)})`
        : "sem dados na janela",
      tone: up > 0 ? "stat-ok" : "stat-zero",
      pressed: activeFilter === "up", filterKey: "up",
      onClick: () => onFilter(activeFilter === "up" ? null : "up"),
      ariaLabel: `${up} de ${summary.total} monitores no ar`,
    }),
    stat({
      label: "Fora do ar", value: down,
      sub: summary.open_incidents
        ? `${summary.open_incidents} incidente(s) aberto(s)`
        : "nenhum incidente aberto",
      tone: down > 0 ? "stat-bad" : "stat-zero",
      pressed: activeFilter === "down", filterKey: "down",
      onClick: () => onFilter(activeFilter === "down" ? null : "down"),
      ariaLabel: `${down} monitores fora do ar`,
    }),
    stat({
      label: "Instáveis", value: degraded,
      sub: "lentos ou falhando, confirmando",
      tone: degraded > 0 ? "stat-warn" : "stat-zero",
      pressed: activeFilter === "degraded", filterKey: "degraded",
      onClick: () => onFilter(activeFilter === "degraded" ? null : "degraded"),
      ariaLabel: `${degraded} monitores instáveis`,
    }),
    stat({
      label: "Certificados vencendo", value: certs.expiring,
      sub: certs.expiring
        ? `menor prazo: ${formatDays(certs.min_days_remaining)}`
        : "nenhum no prazo de aviso",
      tone: certs.expiring > 0 ? "stat-warn" : "stat-zero",
      ariaLabel: `${certs.expiring} certificados vencendo`,
    }),
  ]);
}

/** Stats do detalhe do monitor (latência, uptime, certificado, última checagem). */
export function detailStats(items) {
  return el("div", { class: "grid-stats", role: "group", "aria-label": "Resumo do monitor" },
    items.map((item) => stat({ ...item, onClick: null })));
}

/** Banner global: primeira leitura da tela. Fora = bloco vermelho sólido
 *  com nomes; tudo ok = faixa discreta (calma de propósito). */
export function statusBanner(summary, rows) {
  const counts = summary.counts || {};
  const down = counts.down || 0;
  const degraded = counts.degraded || 0;
  const total = summary.total || 0;
  let cls = "status-banner status-banner-ok";
  let headline;
  let names = "";
  if (down > 0) {
    cls = "status-banner status-banner-down";
    headline = down === 1 ? "1 fora do ar" : `${down} fora do ar`;
    const downNames = (rows || []).filter((r) => r.state === "down").map((r) => r.name);
    if (downNames.length) {
      names = downNames.slice(0, 3).join(" · ")
        + (downNames.length > 3 ? ` · +${downNames.length - 3}` : "");
    }
  } else if (degraded > 0) {
    cls = "status-banner status-banner-warn";
    headline = degraded === 1 ? "1 instável" : `${degraded} instáveis`;
    names = "lentos ou falhando, confirmando";
  } else if (total > 0) {
    headline = total === 1 ? "O monitor está no ar" : `Todos os ${total} monitores no ar`;
  } else {
    cls = "status-banner";
    headline = "Nenhum monitor cadastrado";
  }
  return el("section", { class: cls, role: down > 0 ? "alert" : "status", "aria-label": headline }, [
    el("span", { class: "status-dot", "aria-hidden": "true" }),
    el("span", { class: "status-headline" }, headline),
    names ? el("span", { class: "status-names" }, names) : null,
  ]);
}
