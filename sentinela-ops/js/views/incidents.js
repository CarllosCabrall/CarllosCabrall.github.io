// Incidentes (#/incidentes): abertos primeiro, depois recuperados,
// com filtro por estado e linha do tempo expansível (§8.5).
import { el, panel, loadingPanel, errorPanel } from "../components/ui.js";
import { incidentBlock, incidentTitle, incidentWhen } from "../components/incident-list.js";

const FILTERS = [
  { key: null, label: "Todos" },
  { key: "open", label: "Abertos" },
  { key: "recovered", label: "Recuperados" },
];

export function mountIncidents(ctx, container, initialStatus = null) {
  let destroyed = false;
  let hasLoaded = false;
  let status = initialStatus;
  let lastPayload = null;

  container.replaceChildren(loadingPanel("Carregando incidentes…"));

  async function load(isRefresh = false) {
    let incidents;
    try {
      incidents = await ctx.ds.listIncidents({ status, limit: 100 });
    } catch (err) {
      if (destroyed) return false;
      if (!isRefresh || !hasLoaded) container.replaceChildren(errorPanel(err, () => load(false)));
      else ctx.toast(err.message, true);
      return false;
    }
    if (destroyed) return false;
    if (isRefresh && incidents === lastPayload) return true;
    lastPayload = incidents;
    hasLoaded = true;
    render(incidents);
    return true;
  }

  function render(incidents) {
    const sorted = [...incidents].sort((a, b) =>
      (a.status === b.status ? b.id - a.id : a.status === "open" ? -1 : 1));
    const chips = el("div", { class: "chips", role: "group", "aria-label": "Filtrar incidentes" },
      FILTERS.map((f) => el("button", {
        class: "chip", type: "button",
        "aria-pressed": String(status === f.key),
        onclick: () => { status = f.key; lastPayload = null; load(false); },
      }, f.label)));
    const { section, body } = panel("Incidentes", {
      subtitle: "abertos primeiro; soluço isolado não vira incidente (3 falhas seguidas)",
      headerExtra: chips, flush: true,
    });
    if (!sorted.length) {
      body.append(el("div", { class: "empty-line" }, [
        el("span", { class: "ok-mark", "aria-hidden": "true" }, "✔"),
        status === "open"
          ? "Nenhum incidente aberto. Tudo no ar por aqui."
          : "Nenhum incidente registrado ainda.",
      ]));
    }
    for (const incident of sorted) {
      const details = el("details", { class: "incident-block" }, [
        el("summary", {}, [
          el("span", { class: "incident-title" }, incidentTitle(incident)),
          el("span", { class: "muted small" },
            ` · ${incidentWhen(incident)}${incident.acknowledged_at && incident.status === "open" ? " · já estão olhando" : ""}`),
        ]),
        el("p", { class: "small" },
          el("a", { href: `#/monitor/${incident.monitor_id}?janela=${ctx.window}` },
            "Abrir o monitor →")),
      ]);
      // A linha do tempo completa entra ao expandir (sem peso na lista).
      let filled = false;
      details.addEventListener("toggle", () => {
        if (details.open && !filled) {
          filled = true;
          details.append(incidentBlock(ctx, incident, {
            onChanged: () => { lastPayload = null; load(true); },
          }));
        }
      });
      body.append(details);
    }
    container.replaceChildren(
      el("div", { class: "detail-head" }, [el("h1", {}, "Incidentes")]),
      section,
    );
  }

  load(false);
  return {
    refresh: () => load(true),
    destroy() { destroyed = true; },
  };
}
