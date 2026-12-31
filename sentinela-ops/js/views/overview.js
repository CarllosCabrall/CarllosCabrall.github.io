// Visão geral (#/): 4 stat panels + tabela por gravidade + incidentes
// abertos. Responde em ~3 segundos (§8.3) — sem formulário nem token aqui.
import { el, loadingPanel, errorPanel } from "../components/ui.js";
import { statPanels, statusBanner } from "../components/stat-panel.js";
import { monitorTable } from "../components/monitor-table.js";
import { openIncidentsPanel } from "../components/incident-list.js";

export function mountOverview(ctx, container) {
  const tableState = { filter: null, q: "", sortKey: "severity", sortDir: 1 };
  let table = null;
  let lastPayload = null;
  let lastOpenIds = null;
  let destroyed = false;
  let hasLoaded = false;

  container.replaceChildren(loadingPanel("Carregando monitores…"));

  function render(summary, rows, incidents) {
    const active = document.activeElement;
    const statFocused = active?.dataset?.filter;
    const searchFocused = active?.classList?.contains("search-input");
    const selection = searchFocused ? [active.selectionStart, active.selectionEnd] : null;
    table?.destroy();
    table = monitorTable(ctx, rows, tableState, () => {});
    const stats = statPanels(summary, ctx.window, {
      activeFilter: tableState.filter,
      onFilter: (filter) => {
        tableState.filter = filter;
        render(summary, rows, incidents);
      },
    });
    container.replaceChildren(statusBanner(summary, rows), stats, table.element, openIncidentsPanel(ctx, incidents));
    if (statFocused) {
      container.querySelector(`[data-filter="${statFocused}"]`)?.focus();
    }
    if (searchFocused) {
      const search = container.querySelector(".search-input");
      if (search) {
        search.focus();
        try { search.setSelectionRange(selection[0], selection[1]); } catch { /* type=search */ }
      }
    }
  }

  async function load(isRefresh = false) {
    let summary, rows, incidents;
    try {
      [summary, rows, incidents] = await Promise.all([
        ctx.ds.getSummary(ctx.window),
        ctx.ds.listMonitors(ctx.window),
        ctx.ds.listIncidents({ status: "open", limit: 50 }),
      ]);
    } catch (err) {
      if (!destroyed && (!isRefresh || !hasLoaded)) {
        container.replaceChildren(errorPanel(err, () => load(false)));
      } else if (!destroyed) {
        ctx.toast(err.message, true);
      }
      return false;
    }
    if (destroyed) return false;

    // ETag 304 devolve os mesmos objetos: se nada mudou, não reconstrói
    // a tela (sem piscar, sem roubar foco/scroll — §8.3).
    const payload = [summary, rows, incidents];
    if (isRefresh && lastPayload &&
        payload.every((p, i) => p === lastPayload[i])) {
      return true;
    }
    const openIds = incidents.map((i) => i.id).sort().join(",");
    if (isRefresh && lastOpenIds !== null && openIds !== lastOpenIds) {
      const opened = incidents.filter((i) => !lastOpenIds.split(",").includes(String(i.id)));
      ctx.announce(opened.length
        ? `Novo incidente aberto: ${opened[0].monitor_name || "monitor"}.`
        : "Um incidente foi recuperado.");
    }
    lastPayload = payload;
    lastOpenIds = openIds;
    hasLoaded = true;

    render(summary, rows, incidents);
    return true;
  }

  load(false);
  return {
    refresh: () => load(true),
    destroy() { destroyed = true; table?.destroy(); },
  };
}
