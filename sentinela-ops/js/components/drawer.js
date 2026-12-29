// Drawer lateral (cadastro/edição/configurações) e modais (sobre e
// limites, confirmação) — formulário fora do caminho da tela principal
// (arquitetura §8.5/§8.6). Foco preso, Esc fecha, foco volta ao botão.
import { el } from "./ui.js";

let openCount = 0;
export const isOverlayOpen = () => openCount > 0;

function trapFocus(container, event) {
  if (event.key !== "Tab") return;
  const focusables = container.querySelectorAll(
    "button:not(:disabled), input:not(:disabled), select:not(:disabled), " +
    "textarea:not(:disabled), a[href], summary, [tabindex]:not([tabindex='-1'])");
  if (!focusables.length) return;
  const first = focusables[0];
  const last = focusables[focusables.length - 1];
  if (event.shiftKey && document.activeElement === first) {
    event.preventDefault(); last.focus();
  } else if (!event.shiftKey && document.activeElement === last) {
    event.preventDefault(); first.focus();
  }
}

function openOverlay(build) {
  const previouslyFocused = document.activeElement;
  const overlay = el("div", { class: "overlay" });
  let closed = false;
  const close = () => {
    if (closed) return;
    closed = true;
    openCount -= 1;
    document.removeEventListener("keydown", onKey, true);
    overlay.remove();
    panelNode.remove();
    previouslyFocused?.focus?.();
  };
  const panelNode = build(close);
  const onKey = (event) => {
    if (event.key === "Escape") { event.preventDefault(); close(); }
    else trapFocus(panelNode, event);
  };
  overlay.addEventListener("click", close);
  document.addEventListener("keydown", onKey, true);
  document.body.append(overlay, panelNode);
  openCount += 1;
  const firstField = panelNode.querySelector("input, select, textarea") ||
    panelNode.querySelector("button:not([data-close])") ||
    panelNode.querySelector("button");
  firstField?.focus();
  return close;
}

function drawerShell(title, bodyChildren, footerChildren) {
  return (close) => el("div", {
    class: "drawer", role: "dialog", "aria-modal": "true", "aria-label": title,
  }, [
    el("div", { class: "drawer-header" }, [
      el("h2", {}, title),
      el("button", {
        class: "btn btn-ghost", type: "button", "data-close": "true",
        "aria-label": "Fechar", onclick: close,
      }, "✕"),
    ]),
    el("div", { class: "drawer-body" }, bodyChildren),
    footerChildren ? el("div", { class: "drawer-footer" }, footerChildren(close)) : null,
  ]);
}

function field(label, input, hint = null) {
  const id = `f-${label.toLowerCase().replace(/[^a-z0-9]+/g, "-")}`;
  input.id = id;
  return el("div", { class: "field" }, [
    el("label", { for: id }, label),
    input,
    hint ? el("div", { class: "hint" }, hint) : null,
  ]);
}

function numberInput(value, min, max) {
  return el("input", {
    class: "input", type: "number", value: value ?? "",
    min: String(min), max: String(max), step: "1", inputmode: "numeric",
  });
}

/**
 * Novo/editar monitor. monitor=null cria; senão edita com os valores atuais.
 * onSaved é chamado após salvar (a view recarrega).
 */
export function openMonitorDrawer(ctx, monitor, onSaved) {
  const isEdit = Boolean(monitor);
  const cfg = monitor?.config || {};
  const name = el("input", { class: "input", type: "text", maxlength: "120",
    value: monitor?.name || "", placeholder: "Ex.: Portal do cliente (fictício)", required: true });
  const url = el("input", { class: "input", type: "url", value: monitor?.url || "",
    placeholder: "https://portal.exemplo.invalid/", required: true, spellcheck: "false" });
  const group = el("input", { class: "input", type: "text", maxlength: "60",
    value: monitor?.group_name || "", placeholder: "Opcional — ex.: Produção" });
  const interval = numberInput(cfg.interval_seconds ?? 60, 30, 3600);
  const timeout = numberInput(cfg.timeout_seconds ?? 10, 2, 30);
  const statusMin = numberInput(cfg.expected_status_min ?? 200, 100, 599);
  const statusMax = numberInput(cfg.expected_status_max ?? 399, 100, 599);
  const slowMs = numberInput(cfg.slow_threshold_ms ?? 3000, 100, 60000);
  const failThreshold = numberInput(cfg.fail_threshold ?? 3, 1, 10);
  const recoverThreshold = numberInput(cfg.recover_threshold ?? 2, 1, 10);
  const certWarn = numberInput(cfg.cert_warn_days ?? 21, 1, 90);
  const errorBox = el("div", { class: "form-error", role: "alert", hidden: true });

  const form = el("form", { novalidate: true }, [
    errorBox,
    field("Nome", name, "Como este monitor aparece na tabela."),
    field("URL", url, "Só http/https público. Endereços internos são bloqueados (anti-SSRF)."),
    field("Grupo", group),
    el("div", { class: "field-row" }, [
      field("Intervalo (segundos)", interval, "30 a 3600."),
      field("Timeout (segundos)", timeout, "2 a 30, para a checagem inteira."),
    ]),
    el("div", { class: "field-row" }, [
      field("Status esperado (mín.)", statusMin),
      field("Status esperado (máx.)", statusMax, "200–399 aceita sucesso e redirect."),
    ]),
    field("Limiar de lentidão (ms)", slowMs, "Acima disso a checagem conta como lenta (instável), sem abrir incidente."),
    el("details", { class: "advanced" }, [
      el("summary", {}, "Avançado: incidente e certificado"),
      el("div", { class: "field-row" }, [
        field("Falhas seguidas p/ abrir", failThreshold, "Padrão 3: soluço isolado não vira incidente."),
        field("Sucessos seguidos p/ fechar", recoverThreshold, "Padrão 2."),
      ]),
      field("Avisar certificado (dias)", certWarn, "Sinal visual quando faltarem até estes dias."),
    ]),
  ]);

  let closeFn = () => {};
  form.addEventListener("submit", async (event) => {
    event.preventDefault();
    errorBox.hidden = true;
    const data = {
      name: name.value.trim(),
      url: url.value.trim(),
      group_name: group.value.trim(),
      interval_seconds: Number(interval.value),
      timeout_seconds: Number(timeout.value),
      expected_status_min: Number(statusMin.value),
      expected_status_max: Number(statusMax.value),
      slow_threshold_ms: Number(slowMs.value),
      fail_threshold: Number(failThreshold.value),
      recover_threshold: Number(recoverThreshold.value),
      cert_warn_days: Number(certWarn.value),
    };
    if (!data.name || !data.url) {
      errorBox.textContent = "Informe nome e URL do monitor.";
      errorBox.hidden = false;
      (!data.name ? name : url).focus();
      return;
    }
    try {
      if (isEdit) await ctx.ds.updateMonitor(monitor.id, data);
      else await ctx.ds.createMonitor(data);
      ctx.toast(isEdit ? "Monitor atualizado." : "Monitor criado. A primeira checagem vem já já.");
      closeFn();
      onSaved?.();
    } catch (err) {
      errorBox.textContent = err.message || "Não consegui salvar.";
      errorBox.hidden = false;
      errorBox.scrollIntoView({ block: "nearest" });
    }
  });

  closeFn = openOverlay(drawerShell(
    isEdit ? "Editar monitor" : "Novo monitor",
    [form],
    (close) => [
      el("button", { class: "btn", type: "button", onclick: close }, "Cancelar"),
      el("button", {
        class: "btn btn-primary", type: "button",
        onclick: () => form.requestSubmit(),
      }, isEdit ? "Salvar alterações" : "Criar monitor"),
    ],
  ));
}

/** Configurações: token da aba (sessionStorage), perfil/versão, limites. */
export function openSettingsDrawer(ctx) {
  const token = el("input", {
    class: "input", type: "password", autocomplete: "off", spellcheck: "false",
    placeholder: ctx.hasToken() ? "Token já informado nesta aba" : "Cole o token de administrador",
    "aria-label": "Token de administrador",
  });
  const status = el("p", { class: "muted small", role: "status" },
    ctx.hasToken()
      ? "Há um token guardado só nesta aba (sessionStorage). Ele some ao fechar a aba."
      : "Sem token nesta aba: a tela fica somente leitura.");
  const health = ctx.health || {};

  const body = [
    el("div", { class: "field" }, [
      el("label", { for: "settings-token" }, "Token de administrador"),
      token,
      el("div", { class: "hint" },
        "Necessário para cadastrar, editar, pausar e checar agora. " +
        "Fica só na memória desta aba — nunca na URL nem em log."),
    ]),
    status,
    el("div", { class: "note-form" }, [
      el("button", {
        class: "btn btn-primary btn-sm", type: "button",
        onclick: () => {
          const value = token.value.trim();
          if (!value) { status.textContent = "Cole o token antes de salvar."; return; }
          ctx.setToken(value);
          token.value = "";
          status.textContent = "Token guardado nesta aba. Recarregando os dados…";
          ctx.refresh();
        },
      }, "Salvar token nesta aba"),
      el("button", {
        class: "btn btn-sm", type: "button",
        onclick: () => {
          ctx.setToken("");
          token.value = "";
          status.textContent = "Token removido desta aba.";
          ctx.refresh();
        },
      }, "Remover token"),
    ]),
    el("h3", { class: "panel-title" }, "Sobre esta instalação"),
    el("dl", { class: "kv" }, [
      el("dt", {}, "Modo"), el("dd", {}, ctx.mode === "demo" ? "Demonstração (somente leitura)" : "Sistema real"),
      el("dt", {}, "Perfil"), el("dd", {}, health.profile || "—"),
      el("dt", {}, "Versão"), el("dd", {}, health.version || "—"),
      el("dt", {}, "Escrita"), el("dd", {}, health.write_enabled ? "ativada (com token)" : "desativada"),
      el("dt", {}, "Leitura protegida"), el("dd", {}, health.read_token_required ? "sim, pede token" : "não (uso local)"),
    ]),
    el("p", {}, el("button", {
      class: "btn btn-ghost btn-sm", type: "button",
      onclick: () => openAboutModal(ctx),
    }, "Sobre e limites do monitoramento →")),
  ];
  token.id = "settings-token";
  openOverlay(drawerShell("Configurações", body, (close) => [
    el("button", { class: "btn", type: "button", onclick: close }, "Fechar"),
  ]));
}

/** Modal "Sobre e limites": honestidade sem ocupar a tela (§2.4/§8.6). */
export function openAboutModal(ctx) {
  openOverlay((close) => el("div", {
    class: "modal", role: "dialog", "aria-modal": "true", "aria-label": "Sobre e limites",
  }, [
    el("div", { class: "drawer-header" }, [
      el("h2", {}, "Sobre e limites"),
      el("button", {
        class: "btn btn-ghost", type: "button", "data-close": "true",
        "aria-label": "Fechar", onclick: close,
      }, "✕"),
    ]),
    el("div", { class: "modal-body" }, [
      el("p", {},
        "O Sentinela Ops checa, de fora, se cada URL responde: status HTTP, " +
        "timeout, latência e dias restantes do certificado. Incidente abre " +
        "após 3 falhas seguidas e fecha após 2 sucessos seguidos, com linha do tempo."),
      el("h3", {}, "O que ele não prova"),
      el("ul", {}, [
        el("li", {}, "Disponibilidade externa não prova saúde interna: processo, banco, fila, licença e regra de negócio podem estar quebrados com a página respondendo."),
        el("li", {}, "Um único ponto de checagem não distingue “o site caiu” de “a internet daqui caiu”."),
      ]),
      ctx.mode === "demo"
        ? el("p", {},
            "Esta é a demonstração pública: dados 100% fictícios " +
            "(*.exemplo.invalid), somente leitura. Nenhuma URL real é monitorada aqui.")
        : el("p", {},
            "Uso local: não exponha esta tela na rede sem token de leitura " +
            "ou proxy autenticado."),
      el("p", { class: "muted small" },
        "Projeto de estudo do Carlos, em construção. Sugestões são bem-vindas."),
    ]),
    el("div", { class: "drawer-footer" }, [
      el("button", { class: "btn btn-primary", type: "button", onclick: close }, "Entendi"),
    ]),
  ]));
}

export function openConfirmModal({ title, text, confirmLabel, danger = true, onConfirm }) {
  let closeFn = () => {};
  closeFn = openOverlay((close) => el("div", {
    class: "modal", role: "alertdialog", "aria-modal": "true", "aria-label": title,
  }, [
    el("div", { class: "drawer-header" }, [el("h2", {}, title)]),
    el("div", { class: "modal-body" }, [el("p", {}, text)]),
    el("div", { class: "drawer-footer" }, [
      el("button", { class: "btn", type: "button", onclick: close }, "Cancelar"),
      el("button", {
        class: `btn ${danger ? "btn-danger" : "btn-primary"}`, type: "button",
        onclick: async () => { closeFn(); await onConfirm(); },
      }, confirmLabel),
    ]),
  ]));
}
