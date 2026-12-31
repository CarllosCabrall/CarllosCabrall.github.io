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
 * Novo cliente / editar monitor / importar lista.
 * monitor=null cria (cadastro rápido: só nome + URL, com importação em
 * massa na segunda aba); senão edita com os valores atuais.
 * onSaved é chamado após salvar/importar (a view recarrega).
 * options.startMode: "single" (padrão) ou "import".
 */
export function openMonitorDrawer(ctx, monitor, onSaved, options = {}) {
  const isEdit = Boolean(monitor);
  const cfg = monitor?.config || {};
  const name = el("input", { class: "input", type: "text", maxlength: "120",
    value: monitor?.name || "", placeholder: "Ex.: Cliente Exemplo", required: true,
    autocomplete: "off" });
  const url = el("input", { class: "input", type: "text", inputmode: "url",
    value: monitor?.url || "", placeholder: "portal.exemplo.invalid ou https://portal.exemplo.invalid/",
    required: true, spellcheck: "false", autocomplete: "off" });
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

  // Cadastro rápido: os ajustes ficam recolhidos; se a pessoa mexer
  // neles, o envio usa o cadastro completo com os valores escolhidos.
  let advancedDirty = false;
  const advancedInputs = [group, interval, timeout, statusMin, statusMax,
    slowMs, failThreshold, recoverThreshold, certWarn];
  for (const input of advancedInputs) {
    input.addEventListener("input", () => { advancedDirty = true; });
  }

  const form = el("form", { novalidate: true }, [
    errorBox,
    field("Nome do cliente", name, "Como este cliente aparece na tabela."),
    field("URL", url, isEdit
      ? "Só http/https público. Endereços internos são bloqueados (anti-SSRF)."
      : "Pode colar sem https:// — ele é completado. Só endereço público; interno é bloqueado."),
    isEdit ? null : el("p", { class: "muted small" },
      "Só isso: checagem a cada 60 s, timeout de 10 s, sucesso = HTTP 200–399. " +
      "URL já cadastrada é recusada apontando o cadastro existente."),
    el("details", { class: "advanced" }, [
      el("summary", {}, isEdit
        ? "Ajustes: grupo, intervalo, status, incidente e certificado"
        : "Ajustar padrões (opcional)"),
      field("Grupo", group),
      el("div", { class: "field-row" }, [
        field("Intervalo (segundos)", interval, "30 a 3600. Padrão 60."),
        field("Timeout (segundos)", timeout, "2 a 30, para a checagem inteira. Padrão 10."),
      ]),
      el("div", { class: "field-row" }, [
        field("Status esperado (mín.)", statusMin),
        field("Status esperado (máx.)", statusMax, "200–399 aceita sucesso e redirect."),
      ]),
      field("Limiar de lentidão (ms)", slowMs, "Acima disso a checagem conta como lenta (instável), sem abrir incidente."),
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
    const quick = { name: name.value.trim(), url: url.value.trim() };
    if (!quick.name || !quick.url) {
      errorBox.textContent = "Informe o nome do cliente e a URL.";
      errorBox.hidden = false;
      (!quick.name ? name : url).focus();
      return;
    }
    try {
      if (isEdit || advancedDirty) {
        const data = {
          ...quick,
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
        if (isEdit) await ctx.ds.updateMonitor(monitor.id, data);
        else await ctx.ds.createMonitor(data);
      } else {
        await ctx.ds.createClientQuick(quick);
      }
      ctx.toast(isEdit
        ? "Monitor atualizado."
        : `Cliente ${quick.name} cadastrado. A primeira checagem vem já já.`);
      closeFn();
      onSaved?.();
    } catch (err) {
      errorBox.textContent = err.message || "Não consegui salvar.";
      errorBox.hidden = false;
      errorBox.scrollIntoView({ block: "nearest" });
    }
  });

  if (isEdit) {
    closeFn = openOverlay(drawerShell("Editar monitor", [form], (close) => [
      el("button", { class: "btn", type: "button", onclick: close }, "Cancelar"),
      el("button", {
        class: "btn btn-primary", type: "button",
        onclick: () => form.requestSubmit(),
      }, "Salvar alterações"),
    ]));
    return;
  }

  // --- Importação em massa: colar lista ou abrir .csv/.txt -------------
  const importText = el("textarea", {
    class: "input import-text", rows: "9", spellcheck: "false",
    "aria-label": "Lista de clientes, um por linha no formato nome;url",
    placeholder: "Cliente Exemplo;portal.exemplo.invalid\nOutro Cliente,https://outro.exemplo.invalid/portal",
  });
  const importFile = el("input", {
    type: "file", accept: ".csv,.txt,text/csv,text/plain",
    "aria-label": "Abrir arquivo CSV ou TXT com a lista",
  });
  const importError = el("div", { class: "form-error", role: "alert", hidden: true });
  const importResult = el("div", { class: "import-result", "aria-live": "polite" });
  let previewReady = 0;
  let imported = false;

  const previewButton = el("button", {
    class: "btn", type: "button", onclick: () => runImport(true),
  }, "Conferir lista");
  const importButton = el("button", {
    class: "btn btn-primary", type: "button", disabled: true,
    onclick: () => runImport(false),
  }, "Importar");

  function resetPreview() {
    previewReady = 0;
    imported = false;
    importButton.disabled = true;
    importButton.textContent = "Importar";
    importResult.replaceChildren();
    importError.hidden = true;
  }
  importText.addEventListener("input", resetPreview);
  importFile.addEventListener("change", async () => {
    const file = importFile.files?.[0];
    if (!file) return;
    if (file.size > 64 * 1024) {
      importError.textContent = "Arquivo grande demais (máx. 64 KB, até 200 clientes por vez).";
      importError.hidden = false;
      return;
    }
    importText.value = await file.text();
    resetPreview();
    importText.focus();
  });

  const STATUS_LABEL = {
    ready: "pronta", created: "cadastrado", duplicate: "duplicada",
    error: "erro", ignored: "ignorada",
  };
  function renderImportResult(result) {
    const s = result.summary;
    const parts = result.dry_run
      ? [`${s.ready} pronta(s) para importar`]
      : [`${s.created} cadastrado(s)`];
    if (s.duplicates) parts.push(`${s.duplicates} duplicada(s)`);
    if (s.errors) parts.push(`${s.errors} com erro`);
    if (s.ignored) parts.push(`${s.ignored} ignorada(s)`);
    const rows = result.rows.map((row) => el("tr", {}, [
      el("td", {}, String(row.line)),
      el("td", {}, [
        el("div", { class: "monitor-name" }, row.name || "—"),
        el("div", { class: "monitor-host" }, row.url || "—"),
      ]),
      el("td", {}, [
        el("span", { class: `import-status import-${row.status}` },
          STATUS_LABEL[row.status] || row.status),
        el("div", { class: "muted small" }, row.message || ""),
      ]),
    ]));
    importResult.replaceChildren(
      el("p", { class: "import-summary", role: "status" },
        (result.dry_run ? "Prévia (nada gravado ainda): " : "Importação concluída: ")
        + parts.join(" · ") + "."),
      el("div", { class: "table-wrap import-table-wrap" },
        el("table", { class: "data import-table" }, [
          el("thead", {}, el("tr", {}, [
            el("th", { scope: "col" }, "Linha"),
            el("th", { scope: "col" }, "Cliente / URL"),
            el("th", { scope: "col" }, "Situação"),
          ])),
          el("tbody", {}, rows),
        ])),
    );
  }

  async function runImport(dryRun) {
    importError.hidden = true;
    const text = importText.value.trim();
    if (!text) {
      importError.textContent = "Cole a lista (um cliente por linha, nome;url) ou abra um arquivo .csv/.txt.";
      importError.hidden = false;
      importText.focus();
      return;
    }
    previewButton.disabled = true;
    importButton.disabled = true;
    try {
      const result = dryRun
        ? await ctx.ds.previewImport(text)
        : await ctx.ds.importMonitors(text);
      renderImportResult(result);
      if (dryRun) {
        previewReady = result.summary.ready;
        importButton.disabled = previewReady === 0;
        importButton.textContent = previewReady
          ? `Importar ${previewReady} cliente(s)` : "Importar";
        if (!previewReady) {
          importError.textContent = "Nenhuma linha pronta: corrija os erros/duplicados acima e confira de novo.";
          importError.hidden = false;
        }
      } else {
        imported = true;
        importButton.textContent = "Importado";
        ctx.toast(result.summary.created
          ? `${result.summary.created} cliente(s) cadastrado(s). A primeira checagem vem já já.`
          : "Nenhum cliente novo foi cadastrado — veja o relatório.");
        onSaved?.();
      }
    } catch (err) {
      importError.textContent = err.message || "Não consegui processar a lista.";
      importError.hidden = false;
      if (!dryRun && previewReady) importButton.disabled = false;
    } finally {
      previewButton.disabled = false;
      if (imported) importButton.disabled = true;
    }
  }

  const importPanel = el("div", { class: "import-panel" }, [
    importError,
    el("p", { class: "muted small" },
      "Um cliente por linha: nome;url ou nome,url (grupo opcional: nome;url;grupo). " +
      "Cabeçalho nome;url é ignorado. Até 200 por vez, com os mesmos padrões do cadastro rápido."),
    field("Lista de clientes", importText),
    el("div", { class: "field" }, [
      el("label", { for: "import-file" }, "Ou abrir arquivo .csv/.txt"),
      importFile,
    ]),
    el("div", { class: "import-actions" }, [previewButton, importButton]),
    importResult,
  ]);
  importFile.id = "import-file";

  // Abas: um cliente x importar lista (mesmo drawer, sem sair da tela).
  let mode = options.startMode === "import" ? "import" : "single";
  const tabSingle = el("button", { type: "button", "aria-pressed": "true" }, "Um cliente");
  const tabImport = el("button", { type: "button", "aria-pressed": "false" }, "Importar lista");
  const tabs = el("div", { class: "segmented import-tabs", role: "group",
    "aria-label": "Forma de cadastro" }, [tabSingle, tabImport]);
  const singleWrap = el("div", {}, [form]);
  const importWrap = el("div", { hidden: true }, [importPanel]);
  function setMode(next) {
    mode = next;
    tabSingle.setAttribute("aria-pressed", String(mode === "single"));
    tabImport.setAttribute("aria-pressed", String(mode === "import"));
    singleWrap.hidden = mode !== "single";
    importWrap.hidden = mode !== "import";
    if (footerButton) {
      footerButton.textContent = mode === "import" ? "Conferir / importar" : "Cadastrar cliente";
    }
    (mode === "import" ? importText : name).focus();
  }
  tabSingle.addEventListener("click", () => setMode("single"));
  tabImport.addEventListener("click", () => setMode("import"));

  let footerButton = null;
  closeFn = openOverlay(drawerShell(
    "Novo cliente",
    [tabs, singleWrap, importWrap],
    (close) => [
      el("button", { class: "btn", type: "button", onclick: close }, "Fechar"),
      footerButton = el("button", {
        class: "btn btn-primary", type: "button",
        onclick: () => {
          if (mode === "import") {
            if (imported) closeFn();
            else if (previewReady) runImport(false);
            else runImport(true);
          } else {
            form.requestSubmit();
          }
        },
      }, "Cadastrar cliente"),
    ],
  ));
  if (mode === "import") setMode("import");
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
      el("dt", {}, "Modo"), el("dd", {}, ctx.mode === "demo" ? "Consulta (somente leitura)" : "API"),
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
            "Nesta página os endereços são de exemplo " +
            "(*.exemplo.invalid) e ela é somente leitura: nenhum cadastro é feito aqui.")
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
