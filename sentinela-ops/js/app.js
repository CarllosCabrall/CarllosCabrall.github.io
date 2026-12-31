// Bootstrap + roteador hash + auto-refresh (arquitetura §8).
// Rotas: #/ (visão geral), #/monitor/:id, #/incidentes — a janela de
// tempo vive na query do hash (#/?janela=24h) para compartilhar/recarregar.
import { createDataSource } from "./datasource.js";
import { WINDOWS, formatAgo } from "./format.js";
import { el } from "./components/ui.js";
import { createTopbar } from "./components/topbar.js";
import { openMonitorDrawer, openSettingsDrawer, openAboutModal, isOverlayOpen } from "./components/drawer.js";
import { mountOverview } from "./views/overview.js";
import { mountMonitor } from "./views/monitor.js";
import { mountIncidents } from "./views/incidents.js";

const ds = createDataSource();
document.addEventListener("visibilitychange", () => {
  document.documentElement.classList.toggle("bg-paused", document.hidden);
});
const main = document.getElementById("app");
const bannerRoot = document.getElementById("banner");
const toastRoot = document.getElementById("toast");
const announcer = document.getElementById("announcer");
const footerVersion = document.getElementById("footer-version");
document.getElementById("about-link")?.addEventListener("click", (e) => {
  e.preventDefault();
  openAboutModal(ctx);
});

const storage = {
  get(key) { try { return sessionStorage.getItem(key); } catch { return null; } },
  set(key, value) { try { sessionStorage.setItem(key, value); } catch { /* aba sem storage */ } },
  remove(key) { try { sessionStorage.removeItem(key); } catch { /* idem */ } },
};
let autoRefreshSeconds = Number(storage.get("sentinela_refresh") ?? 15);
if (![0, 15, 30, 60].includes(autoRefreshSeconds)) autoRefreshSeconds = 15;
let lastRefreshAt = null;
let currentView = null;
let currentRouteKey = null;

const ctx = {
  ds,
  mode: ds.mode,
  window: "24h",
  health: null,
  writeEnabled: false,
  autoRefreshSeconds,
  toast(message, isError = false) {
    const node = el("div", { class: `toast${isError ? " toast-error" : ""}`, role: "status" }, message);
    toastRoot.append(node);
    setTimeout(() => node.remove(), 6000);
  },
  announce(message) { announcer.textContent = message; },
  hasToken: () => Boolean(storage.get("sentinela_token")),
  setToken(value) {
    if (value) storage.set("sentinela_token", value);
    else storage.remove("sentinela_token");
  },
  openNewMonitor() {
    openMonitorDrawer(ctx, null, () => refreshCurrent(true));
  },
  openImportClients() {
    openMonitorDrawer(ctx, null, () => refreshCurrent(true), { startMode: "import" });
  },
  refresh: async () => { await refreshHealth(); refreshCurrent(true); },
};

const topbar = createTopbar(ctx, {
  onWindow(window) {
    const { path, params } = parseHash();
    params.set("janela", window);
    location.hash = `#${path}?${params}`;
  },
  onRefresh: () => refreshCurrent(true),
  onAutoRefresh(seconds) {
    autoRefreshSeconds = seconds;
    ctx.autoRefreshSeconds = seconds;
    storage.set("sentinela_refresh", String(seconds));
  },
  onNewMonitor: () => ctx.openNewMonitor(),
  onImportClients: () => ctx.openImportClients(),
  onSettings: () => openSettingsDrawer(ctx),
});
document.getElementById("topbar").replaceChildren(topbar.element);

function parseHash() {
  const raw = location.hash.replace(/^#/, "") || "/";
  const [path, query = ""] = raw.split("?");
  return { path: path || "/", params: new URLSearchParams(query) };
}

async function refreshHealth() {
  try {
    ctx.health = await ds.getHealth();
  } catch {
    ctx.health = null;
  }
  ctx.writeEnabled = ds.mode !== "demo" && Boolean(ctx.health?.write_enabled);
  topbar.setWriteEnabled(ctx.writeEnabled, ds.mode);
  if (footerVersion && ctx.health?.version) {
    footerVersion.textContent = `v${ctx.health.version}`;
  }
  renderBanner();
}

function renderBanner() {
  const banners = [];
  if (ds.mode === "demo") {
    banners.push(el("div", { class: "banner", role: "note" }, [
      el("strong", {}, "Somente leitura —"),
      " cadastro e ações ficam desativados nesta página.",
      el("span", { class: "spacer" }),
      el("button", {
        class: "btn btn-ghost btn-sm", type: "button",
        onclick: () => openAboutModal(ctx),
      }, "Sobre e limites"),
    ]));
  }
  if (ctx.health?.allow_private_targets) {
    banners.push(el("div", { class: "banner banner-error", role: "alert" }, [
      el("strong", {}, "Atenção:"),
      " alvos privados (loopback) liberados só para teste local. Não use assim em produção.",
    ]));
  }
  bannerRoot.replaceChildren(...banners);
}

async function refreshCurrent(force = false) {
  if (!currentView) return;
  // Não rouba foco: com drawer/modal aberto ou digitando, adia o refresh.
  const active = document.activeElement;
  const typing = active && ["INPUT", "TEXTAREA", "SELECT"].includes(active.tagName) &&
    !active.classList.contains("search-input");
  if (!force && (isOverlayOpen() || typing)) return;
  const ok = await currentView.refresh();
  if (ok) lastRefreshAt = Date.now();
}

function route() {
  const { path, params } = parseHash();
  if (path === "app") return; // link "pular para o conteúdo" (#app), não é rota
  const windowParam = params.get("janela");
  ctx.window = WINDOWS.includes(windowParam) ? windowParam : "24h";
  topbar.setWindow(ctx.window);

  let routeName = "overview";
  let mount = () => mountOverview(ctx, main);
  const monitorMatch = path.match(/^\/monitor\/(\d+)$/);
  if (monitorMatch) {
    routeName = "monitor";
    mount = () => mountMonitor(ctx, main, Number(monitorMatch[1]));
  } else if (path === "/incidentes") {
    routeName = "incidents";
    const status = params.get("status");
    mount = () => mountIncidents(ctx, main,
      ["open", "recovered"].includes(status) ? status : null);
  }
  topbar.setRoute(routeName);

  const routeKey = `${path}?janela=${ctx.window}`;
  if (routeKey === currentRouteKey && currentView) {
    refreshCurrent(true);
    return;
  }
  currentRouteKey = routeKey;
  currentView?.destroy();
  currentView = mount();
  lastRefreshAt = Date.now();
  document.title = routeName === "monitor"
    ? "Monitor · Sentinela Ops"
    : routeName === "incidents" ? "Incidentes · Sentinela Ops" : "Sentinela Ops";
}

// Relógio de 1 s: "atualizado há Xs" + dispara o auto-refresh quando vence
// (pausado com a aba oculta; nunca reconstrói se o ETag disser que não mudou).
setInterval(() => {
  if (lastRefreshAt) {
    topbar.setUpdatedText(`atualizado ${formatAgo(lastRefreshAt)}`);
  }
  if (!autoRefreshSeconds || document.hidden) return;
  if (lastRefreshAt && Date.now() - lastRefreshAt >= autoRefreshSeconds * 1000) {
    lastRefreshAt = Date.now(); // evita disparos em rajada
    refreshCurrent(false);
  }
}, 1000);

window.addEventListener("hashchange", route);
refreshHealth().then(route);
