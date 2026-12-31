// Topbar fina (§8.3): marca, navegação, janela de tempo, auto-refresh,
// "atualizado há Xs", novo monitor e configurações. Nada além disso.
import { el, WRITE_REASONS } from "./ui.js";
import { WINDOWS } from "../format.js";

export function createTopbar(ctx, callbacks) {
  const updatedAt = el("span", { class: "updated-at", role: "status" }, "");
  const windowGroup = el("div", { class: "segmented", role: "group", "aria-label": "Janela de tempo" },
    WINDOWS.map((w) => el("button", {
      type: "button",
      "aria-pressed": String(ctx.window === w),
      dataset: { window: w },
      onclick: () => callbacks.onWindow(w),
    }, w)));

  const refreshSelect = el("select", {
    class: "input", id: "auto-refresh", "aria-label": "Atualização automática",
    onchange: (e) => callbacks.onAutoRefresh(Number(e.target.value)),
  }, [
    el("option", { value: "15" }, "a cada 15 s"),
    el("option", { value: "30" }, "a cada 30 s"),
    el("option", { value: "60" }, "a cada 1 min"),
    el("option", { value: "0" }, "manual"),
  ]);
  refreshSelect.value = String(ctx.autoRefreshSeconds);

  const navOverview = el("a", { href: "#/", dataset: { route: "overview" } }, "Visão geral");
  const navIncidents = el("a", { href: "#/incidentes", dataset: { route: "incidents" } }, "Incidentes");

  const newButton = el("button", {
    class: "btn btn-primary", type: "button",
    disabled: !ctx.writeEnabled,
    title: ctx.writeEnabled ? null
      : (ctx.mode === "demo" ? WRITE_REASONS.readOnly : WRITE_REASONS.noToken),
    onclick: () => callbacks.onNewMonitor(),
  }, "+ Novo cliente");
  const importButton = el("button", {
    class: "btn", type: "button",
    disabled: !ctx.writeEnabled,
    title: ctx.writeEnabled ? null
      : (ctx.mode === "demo" ? WRITE_REASONS.readOnly : WRITE_REASONS.noToken),
    onclick: () => callbacks.onImportClients(),
  }, "Importar lista");

  const header = el("header", { class: "topbar" }, [
    el("a", { class: "brand", href: "#/", "aria-label": "Sentinela Ops — visão geral" }, [
      el("span", { class: "brand-mark", "aria-hidden": "true" }),
      "Sentinela Ops",
    ]),
    el("nav", { class: "topnav", "aria-label": "Navegação principal" }, [navOverview, navIncidents]),
    el("span", { class: "spacer" }),
    el("div", { class: "topbar-group" }, [
      el("span", { class: "small muted", id: "window-label" }, "Janela"),
      windowGroup,
    ]),
    el("div", { class: "topbar-group" }, [
      el("button", {
        class: "btn btn-ghost", type: "button", title: "Atualizar agora",
        "aria-label": "Atualizar agora", onclick: () => callbacks.onRefresh(),
      }, "⟳"),
      refreshSelect,
      updatedAt,
    ]),
    importButton,
    newButton,
    el("button", {
      class: "btn btn-ghost", type: "button",
      "aria-label": "Configurações", title: "Configurações",
      onclick: () => callbacks.onSettings(),
    }, "⚙"),
  ]);

  return {
    element: header,
    setWindow(window) {
      for (const btn of windowGroup.querySelectorAll("button")) {
        btn.setAttribute("aria-pressed", String(btn.dataset.window === window));
      }
    },
    setRoute(route) {
      navOverview.setAttribute("aria-current", route === "overview" ? "page" : "false");
      if (route !== "overview") navOverview.removeAttribute("aria-current");
      navIncidents.setAttribute("aria-current", route === "incidents" ? "page" : "false");
      if (route !== "incidents") navIncidents.removeAttribute("aria-current");
    },
    setUpdatedText(text) { updatedAt.textContent = text; },
    setWriteEnabled(enabled, mode) {
      const title = enabled ? "" : (mode === "demo" ? WRITE_REASONS.readOnly : WRITE_REASONS.noToken);
      newButton.disabled = !enabled;
      newButton.title = title;
      importButton.disabled = !enabled;
      importButton.title = title;
    },
  };
}
