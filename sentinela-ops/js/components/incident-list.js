// Incidentes: painel de abertos na visão geral e bloco com linha do
// tempo no detalhe/lista.
import { el, panel, statePill, WRITE_REASONS } from "./ui.js";
import { formatAgo, formatDuration, durationSince, formatDateTime, outcomeLabel } from "../format.js";

export function incidentTitle(incident) {
  const motivo = outcomeLabel(incident.opening_outcome) === "Erro HTTP"
    ? "erro HTTP" : outcomeLabel(incident.opening_outcome);
  return `${incident.monitor_name || "Monitor"} — ${motivo}`;
}

export function incidentWhen(incident, now = Date.now()) {
  if (incident.status === "open") {
    const dur = durationSince(incident.opened_at, now);
    return `aberto ${formatAgo(incident.opened_at, now)}${dur != null ? ` (${formatDuration(dur)})` : ""}`;
  }
  const dur = incident.duration_seconds;
  return `recuperado ${formatAgo(incident.recovered_at, now)}` +
    (dur != null ? ` · durou ${formatDuration(dur)}` : "");
}

/** Painel "Incidentes abertos" da visão geral; vazio = uma linha discreta. */
export function openIncidentsPanel(ctx, incidents) {
  const open = incidents.filter((i) => i.status === "open");
  const { section, body } = panel("Incidentes abertos", {
    subtitle: open.length ? `${open.length} aguardando recuperação` : null,
    flush: true,
  });
  if (!open.length) {
    body.append(el("div", { class: "empty-line" }, [
      el("span", { class: "ok-mark", "aria-hidden": "true" }, "✔"),
      "Nenhum incidente aberto.",
    ]));
    return section;
  }
  for (const incident of open) {
    body.append(el("div", { class: "incident-row" }, [
      statePill("down"),
      el("div", { class: "grow" }, [
        el("span", { class: "incident-title" }, incidentTitle(incident)),
        el("div", { class: "muted small" }, [
          incident.monitor_host ? `${incident.monitor_host} · ` : "",
          incidentWhen(incident),
          incident.acknowledged_at ? " · já estão olhando" : "",
        ]),
      ]),
      el("a", {
        class: "btn btn-sm",
        href: `#/monitor/${incident.monitor_id}?janela=${ctx.window}`,
      }, "Ver linha do tempo"),
    ]));
  }
  return section;
}

const EVENT_CLASS = {
  opened: "ev-opened", recovered: "ev-recovered", cert_warning: "ev-cert_warning",
};

/** Bloco de um incidente com a linha do tempo (+ ack/nota se puder escrever). */
export function incidentBlock(ctx, incident, { onChanged } = {}) {
  const block = el("div", { class: "incident-block" });
  const head = el("div", { class: "incident-block-head" }, [
    statePill(incident.status === "open" ? "down" : "up"),
    el("strong", {}, incident.status === "open" ? "Incidente aberto" : "Incidente recuperado"),
    el("span", { class: "muted small" }, incidentWhen(incident)),
    incident.acknowledged_at && incident.status === "open"
      ? el("span", { class: "badge badge-info" }, "JÁ ESTÃO OLHANDO") : null,
  ]);
  block.append(head);

  const events = incident.events || [];
  if (events.length) {
    block.append(el("ol", { class: "timeline" }, events.map((event) =>
      el("li", { class: EVENT_CLASS[event.kind] || "" }, [
        el("div", { class: "ev-when" }, formatDateTime(event.at)),
        el("div", { class: "ev-detail" }, event.detail),
      ]))));
  } else {
    block.append(el("p", { class: "muted small" }, "Sem eventos registrados."));
  }

  if (incident.status === "open") {
    const actions = el("div", { class: "note-form" });
    if (!incident.acknowledged_at) {
      actions.append(el("button", {
        class: "btn btn-sm", type: "button",
        disabled: !ctx.writeEnabled,
        title: ctx.writeEnabled ? null
          : (ctx.mode === "demo" ? WRITE_REASONS.readOnly : WRITE_REASONS.noToken),
        onclick: async () => {
          try {
            await ctx.ds.ackIncident(incident.id);
            ctx.toast("Marcado como “já estou olhando”.");
            onChanged?.();
          } catch (err) { ctx.toast(err.message, true); }
        },
      }, "Já estou olhando"));
    }
    const noteInput = el("input", {
      class: "input", type: "text", maxlength: "500",
      placeholder: "Adicionar nota à linha do tempo…",
      "aria-label": "Nota para a linha do tempo",
      disabled: !ctx.writeEnabled,
      title: ctx.writeEnabled ? null
        : (ctx.mode === "demo" ? WRITE_REASONS.readOnly : WRITE_REASONS.noToken),
    });
    const noteBtn = el("button", {
      class: "btn btn-sm", type: "submit", disabled: !ctx.writeEnabled,
    }, "Adicionar nota");
    const form = el("form", { class: "note-form" }, [noteInput, noteBtn]);
    form.addEventListener("submit", async (event) => {
      event.preventDefault();
      const note = noteInput.value.trim();
      if (!note) return;
      try {
        await ctx.ds.addNote(incident.id, note);
        ctx.toast("Nota registrada na linha do tempo.");
        onChanged?.();
      } catch (err) { ctx.toast(err.message, true); }
    });
    block.append(actions, form);
    if (!ctx.writeEnabled) {
      block.append(el("p", { class: "muted small" },
        ctx.mode === "demo"
          ? "Somente leitura nesta página: reconhecer e anotar ficam desativados aqui."
          : "Reconhecer e anotar pedem o token de administrador (Configurações)."));
    }
  }
  return block;
}
