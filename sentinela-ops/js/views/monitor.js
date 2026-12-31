// Detalhe do monitor (#/monitor/:id): stats, gráfico de latência com
// limiar e faixa de incidente, state timeline, incidentes com linha do
// tempo, configuração (leitura) e checagens paginadas (§8.4).
import { el, statePill, panel, loadingPanel, errorPanel, WRITE_REASONS } from "../components/ui.js";
import { detailStats } from "../components/stat-panel.js";
import { incidentBlock } from "../components/incident-list.js";
import { openMonitorDrawer, openConfirmModal } from "../components/drawer.js";
import { drawLatencyChart, drawStateTimeline } from "../charts.js";
import {
  formatLatency, formatPercent, formatDays, formatAgo, reasonText,
  windowLabel, seriesSummary, outcomeLabel, outcomeClass, formatDateTime,
} from "../format.js";

export function mountMonitor(ctx, container, monitorId) {
  let destroyed = false;
  let hasLoaded = false;
  let cleanups = [];
  let lastPayload = null;
  // Paginação das checagens: pilha de cursores (Anterior/Próxima).
  let checksCursor = null;
  let cursorStack = [];
  let checksPage = null;

  container.replaceChildren(loadingPanel("Carregando monitor…"));

  const destroyCharts = () => { cleanups.forEach((fn) => fn()); cleanups = []; };

  async function load(isRefresh = false) {
    let detail, series, incidents;
    try {
      [detail, series, incidents] = await Promise.all([
        ctx.ds.getMonitor(monitorId, ctx.window),
        ctx.ds.getSeries(monitorId, ctx.window),
        ctx.ds.listIncidents({ monitorId, limit: 20 }),
      ]);
      if (!isRefresh || checksPage === null) {
        checksPage = await ctx.ds.listChecks(monitorId, checksCursor, 20);
      }
    } catch (err) {
      if (destroyed) return false;
      if (!isRefresh || !hasLoaded) container.replaceChildren(errorPanel(err, () => load(false)));
      else ctx.toast(err.message, true);
      return false;
    }
    if (destroyed) return false;
    const payload = [detail, series, incidents];
    if (isRefresh && lastPayload && payload.every((p, i) => p === lastPayload[i])) {
      return true; // ETag: nada mudou, não reconstrói
    }
    lastPayload = payload;
    hasLoaded = true;
    render(detail, series, incidents);
    return true;
  }

  function actionsMenu(detail) {
    const menu = el("div", { class: "menu", role: "menu", hidden: true });
    const toggle = el("button", {
      class: "btn", type: "button", "aria-haspopup": "menu",
      "aria-expanded": "false", "aria-label": "Mais ações do monitor",
      onclick: () => {
        menu.hidden = !menu.hidden;
        toggle.setAttribute("aria-expanded", String(!menu.hidden));
      },
    }, "⋯");
    const closeOnOutside = (event) => {
      if (!menu.hidden && !event.target.closest(".menu-wrap")) {
        menu.hidden = true;
        toggle.setAttribute("aria-expanded", "false");
      }
    };
    document.addEventListener("click", closeOnOutside);
    cleanups.push(() => document.removeEventListener("click", closeOnOutside));

    const writeTitle = ctx.writeEnabled ? null
      : (ctx.mode === "demo" ? WRITE_REASONS.readOnly : WRITE_REASONS.noToken);
    const paused = detail.state === "paused" || detail.enabled === false;
    menu.append(
      el("button", {
        type: "button", role: "menuitem", disabled: !ctx.writeEnabled, title: writeTitle,
        onclick: async () => {
          menu.hidden = true;
          try {
            await ctx.ds.updateMonitor(detail.id, { enabled: paused });
            ctx.toast(paused ? "Monitor retomado." : "Monitor pausado.");
            lastPayload = null; load(true);
          } catch (err) { ctx.toast(err.message, true); }
        },
      }, paused ? "Retomar monitoramento" : "Pausar monitoramento"),
      el("button", {
        type: "button", role: "menuitem", disabled: !ctx.writeEnabled, title: writeTitle,
        onclick: () => {
          menu.hidden = true;
          openMonitorDrawer(ctx, detail, () => { lastPayload = null; load(true); });
        },
      }, "Editar monitor"),
      el("button", {
        type: "button", role: "menuitem", class: "menu-danger",
        disabled: !ctx.writeEnabled, title: writeTitle,
        onclick: () => {
          menu.hidden = true;
          openConfirmModal({
            title: "Excluir monitor?",
            text: `Excluir “${detail.name}” apaga também o histórico de checagens e incidentes dele. Não dá para desfazer.`,
            confirmLabel: "Excluir monitor",
            onConfirm: async () => {
              try {
                await ctx.ds.deleteMonitor(detail.id);
                ctx.toast("Monitor excluído.");
                location.hash = `#/?janela=${ctx.window}`;
              } catch (err) { ctx.toast(err.message, true); }
            },
          });
        },
      }, "Excluir monitor"),
    );
    return el("div", { class: "menu-wrap" }, [toggle, menu]);
  }

  function checksTable(detail) {
    const { section, body } = panel("Últimas checagens", {
      subtitle: "20 por página, mais recentes primeiro", flush: true,
    });
    const items = checksPage?.items || [];
    if (!items.length) {
      body.append(el("div", { class: "empty-line" },
        detail.state === "paused"
          ? "Monitor pausado: nenhuma checagem é feita enquanto estiver pausado."
          : "Nenhuma checagem registrada ainda."));
      return section;
    }
    const phase = (v) => (v == null ? "—" : formatLatency(v));
    const rows = items.map((check) => el("tr", {}, [
      el("td", { class: "nowrap" }, [
        el("div", {}, formatDateTime(check.checked_at)),
        el("div", { class: "muted small" }, formatAgo(check.checked_at)),
      ]),
      el("td", { class: outcomeClass(check.outcome) },
        outcomeLabel(check.outcome, check.http_status)),
      el("td", { class: "nowrap" }, formatLatency(check.latency_ms)),
      el("td", { class: "phases" },
        `DNS ${phase(check.dns_ms)} · conexão ${phase(check.connect_ms)} · ` +
        `TLS ${phase(check.tls_ms)} · 1º byte ${phase(check.ttfb_ms)}`),
      el("td", { class: "nowrap" },
        check.cert_days_remaining != null ? formatDays(check.cert_days_remaining) : "—"),
      el("td", { class: "muted small" }, check.error_detail || "—"),
    ]));
    body.append(el("div", { class: "table-wrap" },
      el("table", { class: "data checks-data" }, [
        el("caption", { class: "sr-only" }, "Checagens recentes do monitor, com tempos por fase."),
        el("thead", {}, el("tr", {}, [
          el("th", { scope: "col" }, "Quando"),
          el("th", { scope: "col" }, "Resultado"),
          el("th", { scope: "col" }, "Latência"),
          el("th", { scope: "col" }, "Fases"),
          el("th", { scope: "col" }, "Certificado"),
          el("th", { scope: "col" }, "Detalhe"),
        ])),
        el("tbody", {}, rows),
      ])));
    const pageNum = cursorStack.length + 1;
    body.append(el("div", { class: "pagination" }, [
      el("span", {}, `Página ${pageNum}`),
      el("button", {
        class: "btn btn-sm", type: "button", disabled: !cursorStack.length,
        onclick: async () => {
          checksCursor = cursorStack.pop() ?? null;
          checksPage = await ctx.ds.listChecks(monitorId, checksCursor, 20);
          lastPayload = null; load(true);
        },
      }, "← Anterior"),
      el("button", {
        class: "btn btn-sm", type: "button", disabled: !checksPage.next_cursor,
        onclick: async () => {
          cursorStack.push(checksCursor);
          checksCursor = checksPage.next_cursor;
          checksPage = await ctx.ds.listChecks(monitorId, checksCursor, 20);
          lastPayload = null; load(true);
        },
      }, "Próxima →"),
    ]));
    return section;
  }

  function render(detail, series, incidents) {
    destroyCharts();
    const stats = detail.stats || {};
    const cfg = detail.config || {};
    const writeTitle = ctx.writeEnabled ? null
      : (ctx.mode === "demo" ? WRITE_REASONS.readOnly : WRITE_REASONS.noToken);

    const head = el("div", { class: "detail-head" }, [
      el("a", { class: "back-link", href: `#/?janela=${ctx.window}` }, "← Monitores"),
      el("div", {}, [
        el("h1", {}, detail.name),
        " ",
        statePill(detail.state),
        el("div", { class: "detail-url" }, detail.url),
        el("div", { class: "muted small" }, reasonText(detail) || ""),
      ]),
      el("span", { class: "spacer" }),
      el("button", {
        class: "btn btn-primary", type: "button",
        disabled: !ctx.writeEnabled || detail.state === "paused",
        title: detail.state === "paused"
          ? "Monitor pausado: retome antes de checar."
          : writeTitle,
        onclick: async (event) => {
          event.target.disabled = true;
          event.target.textContent = "Checando…";
          try {
            const result = await ctx.ds.checkNow(detail.id);
            ctx.toast(`Checagem feita: ${outcomeLabel(result.check?.outcome, result.check?.http_status)}.`);
            checksCursor = null; cursorStack = []; checksPage = null;
            lastPayload = null; load(true);
          } catch (err) {
            ctx.toast(err.message, true);
            event.target.disabled = false;
            event.target.textContent = "Checar agora";
          }
        },
      }, "Checar agora"),
      actionsMenu(detail),
    ]);

    const statsRow = detailStats([
      {
        label: "Latência atual", value: formatLatency(stats.latency_ms ?? detail.latency_ms),
        sub: detail.http_status ? `HTTP ${detail.http_status}` : outcomeLabel(detail.last_outcome),
        ariaLabel: `Latência atual ${formatLatency(detail.latency_ms)}`,
      },
      {
        label: `Uptime (${windowLabel(ctx.window)})`,
        value: formatPercent(stats.uptime_percent ?? detail.uptime_percent),
        sub: "sucessos sobre checagens da janela",
        tone: (detail.uptime_percent ?? 100) >= 99 ? "stat-ok"
          : (detail.uptime_percent ?? 100) >= 95 ? "stat-warn" : "stat-bad",
        ariaLabel: `Uptime ${formatPercent(detail.uptime_percent)}`,
      },
      {
        label: "Certificado",
        value: detail.cert_days_remaining != null ? formatDays(detail.cert_days_remaining) : "—",
        sub: detail.cert_issuer || (detail.cert_days_remaining != null ? "restantes" : "sem certificado (http)"),
        tone: detail.cert_days_remaining != null && detail.cert_days_remaining <= 7 ? "stat-bad"
          : detail.cert_days_remaining != null && detail.cert_days_remaining <= (detail.cert_warn_days ?? 21)
            ? "stat-warn" : "",
        ariaLabel: `Certificado: ${formatDays(detail.cert_days_remaining)}`,
      },
      {
        label: "Última checagem",
        value: detail.state === "paused" ? "pausado" : formatAgo(detail.last_checked_at),
        sub: detail.next_check_at && detail.state !== "paused"
          ? `próxima ${formatAgo(detail.next_check_at)}` : "sem próxima agendada",
        ariaLabel: `Última checagem ${formatAgo(detail.last_checked_at)}`,
      },
    ]);

    // Gráfico de latência.
    const latencyCanvas = el("canvas", {
      class: "chart-canvas", role: "img", tabindex: "0",
      "aria-label": seriesSummary(series.points, ctx.window) +
        " Use as setas esquerda e direita para navegar pelos pontos.",
    });
    const tooltip = el("div", { class: "chart-tooltip", hidden: true });
    const latencyPanel = panel(`Latência (${windowLabel(ctx.window)})`, {
      subtitle: "passe o mouse ou use as setas do teclado",
    }, [
      el("div", { class: "chart-wrap" }, [latencyCanvas, tooltip]),
      el("div", { class: "chart-legend" }, [
        el("span", {}, [el("span", { class: "legend-swatch", "aria-hidden": "true" }), "latência"]),
        el("span", {}, [el("span", { class: "legend-swatch legend-dashed", "aria-hidden": "true" }),
          `limiar de lentidão ${formatLatency(series.slow_threshold_ms ?? cfg.slow_threshold_ms)}`]),
        el("span", {}, [el("span", { class: "legend-swatch legend-band", "aria-hidden": "true" }),
          "período de incidente"]),
      ]),
    ]);
    latencyPanel.body.querySelector(".legend-swatch").style.background = "#b8b8c0";

    // State timeline.
    const timelineCanvas = el("canvas", {
      class: "chart-canvas chart-canvas-sm", role: "img",
      "aria-label": `Estado ao longo das últimas ${windowLabel(ctx.window)}: ` +
        ((series.state_segments || []).length
          ? series.state_segments.map((s) => s.state).join(", ")
          : "sem segmentos registrados"),
    });
    const timelinePanel = panel("Estado ao longo do tempo", {}, [
      timelineCanvas,
      el("div", { class: "chart-legend" }, [
        ["#4ade80", "operacional"], ["#fbbf24", "instável"],
        ["#ff2d2d", "fora do ar"], ["#9ca3af", "pausado/sem dados"],
      ].map(([color, label]) => {
        const swatch = el("span", { class: "legend-swatch legend-band", "aria-hidden": "true" });
        swatch.style.background = color;
        swatch.style.borderColor = color;
        return el("span", {}, [swatch, label]);
      })),
    ]);

    // Incidentes + configuração lado a lado.
    const incidentsPanel = panel("Incidentes e linha do tempo", { flush: true }, []);
    if (incidents.length) {
      for (const incident of incidents) {
        incidentsPanel.body.append(incidentBlock(ctx, incident, {
          onChanged: () => { lastPayload = null; load(true); },
        }));
      }
    } else {
      incidentsPanel.body.append(el("div", { class: "empty-line" }, [
        el("span", { class: "ok-mark", "aria-hidden": "true" }, "✔"),
        "Nenhum incidente registrado para este monitor.",
      ]));
    }

    const phases = stats.phases_ms || {};
    const phase = (v) => (v == null ? "—" : formatLatency(v));
    const configPanel = panel("Configuração", { subtitle: "somente leitura aqui" }, [
      el("dl", { class: "kv" }, [
        el("dt", {}, "Grupo"), el("dd", {}, detail.group_name || "—"),
        el("dt", {}, "Intervalo"), el("dd", {}, `a cada ${cfg.interval_seconds ?? "—"} s`),
        el("dt", {}, "Timeout"), el("dd", {}, `${cfg.timeout_seconds ?? "—"} s`),
        el("dt", {}, "Status esperado"),
        el("dd", {}, `${cfg.expected_status_min ?? "—"}–${cfg.expected_status_max ?? "—"}`),
        el("dt", {}, "Limiar de lentidão"), el("dd", {}, formatLatency(cfg.slow_threshold_ms)),
        el("dt", {}, "Abre incidente"), el("dd", {}, `${cfg.fail_threshold ?? 3} falhas seguidas`),
        el("dt", {}, "Fecha incidente"), el("dd", {}, `${cfg.recover_threshold ?? 2} sucessos seguidos`),
        el("dt", {}, "Aviso de certificado"), el("dd", {}, `${cfg.cert_warn_days ?? 21} dias antes`),
        el("dt", {}, "Última checagem (fases)"),
        el("dd", {}, `DNS ${phase(phases.dns_ms)} · conexão ${phase(phases.connect_ms)} · ` +
                     `TLS ${phase(phases.tls_ms)} · 1º byte ${phase(phases.ttfb_ms)}`),
      ]),
      !ctx.writeEnabled
        ? el("p", { class: "muted small" },
            ctx.mode === "demo"
              ? "Somente leitura nesta página: editar, pausar e checar agora ficam desativados aqui."
              : "Editar, pausar e checar agora pedem o token de administrador (Configurações).")
        : null,
    ]);

    container.replaceChildren(
      head, statsRow, latencyPanel.section, timelinePanel.section,
      el("div", { class: "grid-2col" }, [incidentsPanel.section, configPanel.section]),
      checksTable(detail),
    );

    cleanups.push(drawLatencyChart(latencyCanvas, tooltip, {
      points: series.points || [],
      slowThresholdMs: series.slow_threshold_ms ?? cfg.slow_threshold_ms,
      incidents, window: ctx.window,
    }));
    cleanups.push(drawStateTimeline(timelineCanvas, series.state_segments || [], ctx.window));
  }

  load(false);
  return {
    refresh: () => load(true),
    destroy() { destroyed = true; destroyCharts(); },
  };
}
