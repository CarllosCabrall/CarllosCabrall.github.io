// Helpers de DOM compartilhados. Tudo é montado com textContent —
// nenhum dado do servidor entra via innerHTML (arquitetura §11.6).
import { stateMeta } from "../format.js";

/** el("div", {class: "panel", role: "status"}, [filhos ou textos]) */
export function el(tag, attrs = {}, children = []) {
  const node = document.createElement(tag);
  for (const [key, value] of Object.entries(attrs)) {
    if (value == null || value === false) continue;
    if (key === "class") node.className = value;
    else if (key.startsWith("on") && typeof value === "function") {
      node.addEventListener(key.slice(2).toLowerCase(), value);
    } else if (key === "dataset") {
      for (const [dk, dv] of Object.entries(value)) node.dataset[dk] = dv;
    } else if (value === true) node.setAttribute(key, "");
    else node.setAttribute(key, String(value));
  }
  for (const child of [].concat(children)) {
    if (child == null || child === false) continue;
    node.append(child.nodeType ? child : document.createTextNode(String(child)));
  }
  return node;
}

/** Pill de estado: cor + ícone + texto, nunca só cor (§8.1.4). */
export function statePill(state) {
  const meta = stateMeta(state);
  return el("span", { class: `pill ${meta.className}` }, [
    el("span", { class: "pill-icon", "aria-hidden": "true" }, meta.icon),
    meta.label,
  ]);
}

export function panel(title, { subtitle = null, headerExtra = null, flush = false } = {}, bodyChildren = []) {
  const header = el("div", { class: "panel-header" }, [
    el("h2", { class: "panel-title" }, title),
    subtitle ? el("span", { class: "panel-subtitle" }, subtitle) : null,
    el("span", { class: "spacer" }),
    headerExtra,
  ]);
  const body = el("div", { class: flush ? "panel-body-flush" : "panel-body" }, bodyChildren);
  return { section: el("section", { class: "panel", "aria-label": title }, [header, body]), body, header };
}

export function loadingPanel(text = "Carregando…") {
  return el("section", { class: "panel", "aria-busy": "true" },
    el("div", { class: "loading", role: "status" }, text));
}

export function errorPanel(error, onRetry) {
  const isAuth = error?.status === 401 || error?.code === "unauthorized";
  return el("section", { class: "panel error-state", role: "alert" }, [
    el("div", { class: "panel-body" }, [
      el("h2", { class: "panel-title" }, "Não consegui carregar"),
      el("p", { class: "muted" }, error?.message || "Erro inesperado."),
      isAuth
        ? el("p", { class: "muted small" },
            "A leitura está protegida por token: abra Configurações (topo da tela) e informe o token de administrador.")
        : null,
      onRetry
        ? el("p", {}, el("button", { class: "btn", type: "button", onclick: onRetry }, "Tentar novamente"))
        : null,
    ]),
  ]);
}

export function emptyState(title, text, action = null) {
  return el("div", { class: "empty-state" }, [
    el("h2", {}, title),
    el("p", {}, text),
    action,
  ]);
}

/** Botão de ação de escrita; na demo/sem token fica desabilitado COM explicação. */
export function writeButton(label, { enabled, reason, primary = false, small = false, onClick }) {
  const btn = el("button", {
    class: `btn${primary ? " btn-primary" : ""}${small ? " btn-sm" : ""}`,
    type: "button",
    disabled: !enabled,
    title: enabled ? null : reason,
    "aria-describedby": enabled ? null : undefined,
    onclick: enabled ? onClick : null,
  }, label);
  return btn;
}

export const WRITE_REASONS = {
  demo: "Demonstração somente leitura: esta ação funciona no sistema real, com token de administrador.",
  noToken: "Escrita desativada: configure o token de administrador no servidor (private/.env) e informe-o em Configurações.",
};
