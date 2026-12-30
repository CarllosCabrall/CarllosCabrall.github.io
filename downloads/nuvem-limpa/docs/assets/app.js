"use strict";
/* Demo pública do NuvemLimpa: tudo vem de assets/demo-scan.json,
   gerado por `nuvemlimpa demo` a partir de uma conta fictícia.
   Sem CDN, sem rastreamento. */
const ROTULO = {critica:"Crítica", alta:"Alta", media:"Média", baixa:"Baixa", informativa:"Informativa"};
const COR = {critica:"#ff5d73", alta:"#ff9f43", media:"#ffd166", baixa:"#4cc9f0", informativa:"#8b9bb4"};
const ORDEM = {critica:0, alta:1, media:2, baixa:3, informativa:4};
const reduzMovimento = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
const moeda = v => "US$ " + v.toLocaleString("pt-BR", {minimumFractionDigits:2, maximumFractionDigits:2});
const esc = s => String(s ?? "").replace(/[&<>"']/g, c =>
  ({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));

let dados = null;

function animarNumero(el, destino, formatar) {
  if (reduzMovimento) { el.textContent = formatar(destino); return; }
  const inicio = performance.now(), duracao = 900;
  const passo = agora => {
    const t = Math.min(1, (agora - inicio) / duracao);
    el.textContent = formatar(destino * (1 - Math.pow(1 - t, 3)));
    if (t < 1) requestAnimationFrame(passo);
  };
  requestAnimationFrame(passo);
}

function rosca(porSeveridade) {
  const total = Object.values(porSeveridade).reduce((a, b) => a + b, 0) || 1;
  const raio = 70, circ = 2 * Math.PI * raio;
  let acumulado = 0, fatias = "";
  for (const sev of Object.keys(ORDEM)) {
    const n = porSeveridade[sev] || 0;
    if (!n) continue;
    const fracao = n / total;
    fatias += `<circle cx="90" cy="90" r="${raio}" fill="none" stroke="${COR[sev]}"
      stroke-width="26" stroke-dasharray="${(fracao * circ).toFixed(1)} ${circ.toFixed(1)}"
      stroke-dashoffset="${(-acumulado * circ).toFixed(1)}"
      transform="rotate(-90 90 90)"><title>${ROTULO[sev]}: ${n}</title></circle>`;
    acumulado += fracao;
  }
  document.getElementById("grafico-severidade").innerHTML =
    `<svg viewBox="0 0 180 180" width="180" height="180" aria-hidden="true">${fatias}
     <text x="90" y="86" text-anchor="middle" fill="#e6eefc" font-size="30" font-weight="700">${total}</text>
     <text x="90" y="108" text-anchor="middle" fill="#9db4d4" font-size="12">achados</text></svg>`;
  document.getElementById("grafico-severidade").setAttribute("aria-label",
    "Achados por severidade: " + Object.keys(ORDEM)
      .map(s => `${ROTULO[s]} ${porSeveridade[s] || 0}`).join(", "));
  document.getElementById("legenda-severidade").innerHTML = Object.keys(ORDEM)
    .map(s => `<li><span class="ponto" style="background:${COR[s]}"></span>${ROTULO[s]}: <strong>${porSeveridade[s] || 0}</strong></li>`)
    .join("");
}

function barras(id, itens, formatar) {
  const max = Math.max(...itens.map(i => i.valor), 0.01);
  document.getElementById(id).innerHTML = itens.map(i => `
    <div class="barra-linha"><span>${esc(i.rotulo)}</span><strong>${formatar(i.valor)}</strong>
    <div class="barra-trilho"><div class="barra" style="width:${(i.valor / max * 100).toFixed(1)}%"></div></div></div>`
  ).join("") || "<p class='sub'>Sem dados.</p>";
  document.getElementById(id).setAttribute("aria-label",
    itens.map(i => `${i.rotulo}: ${formatar(i.valor)}`).join("; "));
}

function detalhe(a) {
  const breakdown = a.score_breakdown
    .map(b => `<li>${esc(b.fator)}: ${b.pontos > 0 ? "+" : ""}${b.pontos} — ${esc(b.motivo)}</li>`).join("");
  const eco = a.economia_mensal_usd
    ? `<p>💰 Economia estimada: <strong>até ${moeda(a.economia_mensal_usd)}/mês</strong>
       (confiança ${esc(a.economia_confianca)})<br><span class="sub">${esc(a.economia_formula || "")}</span></p>`
    : "";
  return `<p><code>${esc(a.check_id)}</code> · ${esc(a.recurso.servico)} · ${esc(a.recurso.regiao)}
    · fingerprint <code>${esc(a.fingerprint)}</code></p>
    <p>Evidência: <code>${esc(JSON.stringify(a.evidencia))}</code></p>${eco}
    <p><strong>Recomendação:</strong> ${esc(a.recomendacao)}</p>
    <p><strong>Por que esta severidade?</strong></p><ul>${breakdown}</ul>`;
}

function renderizarTabela() {
  if (!dados) return; // filtro mexido antes do JSON carregar (ou se ele falhar)
  const busca = document.getElementById("f-busca").value.trim().toLowerCase();
  const sev = document.getElementById("f-severidade").value;
  const cat = document.getElementById("f-categoria").value;
  const servico = document.getElementById("f-servico").value;
  const ordem = document.getElementById("f-ordem").value;
  let lista = dados.achados.filter(a =>
    (!sev || a.severidade === sev) && (!cat || a.categoria === cat) &&
    (!servico || a.recurso.servico === servico) &&
    (!busca || JSON.stringify(a).toLowerCase().includes(busca)));
  lista.sort((x, y) => ordem === "economia"
    ? (y.economia_mensal_usd || 0) - (x.economia_mensal_usd || 0)
    : ORDEM[x.severidade] - ORDEM[y.severidade] || y.pontos - x.pontos ||
      (y.economia_mensal_usd || 0) - (x.economia_mensal_usd || 0));
  document.getElementById("contagem").textContent =
    `${lista.length} de ${dados.achados.length} achados`;
  document.getElementById("vazio").hidden = lista.length > 0;
  document.getElementById("corpo-tabela").innerHTML = lista.map((a, i) => `
    <tr class="linha" tabindex="0" data-i="${i}" aria-expanded="false"
        aria-label="${esc(a.titulo)} em ${esc(a.recurso.nome)}. Pressione Enter para detalhes.">
      <td><span class="sev sev-${a.severidade}">${ROTULO[a.severidade]}</span>
          <div class="pts">${a.pontos} pts</div></td>
      <td><strong>${esc(a.titulo)}</strong><div class="pts"><code>${esc(a.check_id)}</code></div></td>
      <td><code>${esc(a.recurso.nome)}</code><div class="pts">${esc(a.recurso.servico)} · ${esc(a.recurso.regiao)}</div></td>
      <td>${a.economia_mensal_usd ? "até " + moeda(a.economia_mensal_usd) : "—"}</td>
      <td aria-hidden="true">▾</td>
    </tr>
    <tr class="detalhe" hidden><td colspan="5">${detalhe(a)}</td></tr>`).join("");
  document.querySelectorAll("#corpo-tabela tr.linha").forEach(tr => {
    const alternar = () => {
      const det = tr.nextElementSibling;
      det.hidden = !det.hidden;
      tr.setAttribute("aria-expanded", String(!det.hidden));
    };
    tr.addEventListener("click", alternar);
    tr.addEventListener("keydown", e => {
      if (e.key === "Enter" || e.key === " ") { e.preventDefault(); alternar(); }
    });
  });
}

function animarKpis(r) {
  animarNumero(document.getElementById("kpi-nota"), r.nota_saude,
    v => `${Math.round(v)}/100 · ${r.conceito}`);
  animarNumero(document.getElementById("kpi-economia"), r.economia_mensal_usd,
    v => moeda(v) + "/mês");
  animarNumero(document.getElementById("kpi-criticas"), r.por_severidade.critica,
    v => String(Math.round(v)));
  animarNumero(document.getElementById("kpi-recursos"), dados.scan.recursos_analisados,
    v => String(Math.round(v)));
}

function renderizarTudo() {
  const r = dados.resumo;
  document.getElementById("aviso-carregamento").hidden = true;
  // Contagem só quando os KPIs entram na tela (senão ela termina
  // antes de a pessoa rolar até lá e ninguém vê).
  const kpis = document.querySelector(".kpis");
  if ("IntersectionObserver" in window && !reduzMovimento) {
    const observador = new IntersectionObserver(entradas => {
      if (entradas.some(e => e.isIntersecting)) {
        observador.disconnect();
        animarKpis(r);
      }
    }, {threshold: 0.25});
    observador.observe(kpis);
  } else {
    animarKpis(r);
  }

  rosca(r.por_severidade);
  barras("grafico-economia",
    dados.recomendacoes.filter(x => x.economia_mensal_usd > 0)
      .sort((a, b) => b.economia_mensal_usd - a.economia_mensal_usd).slice(0, 6)
      .map(x => ({rotulo: x.check_id.replace("CUSTO-", ""), valor: x.economia_mensal_usd})),
    v => moeda(v) + "/mês");
  const porServico = {};
  dados.achados.forEach(a => { porServico[a.recurso.servico] = (porServico[a.recurso.servico] || 0) + 1; });
  barras("grafico-servico",
    Object.entries(porServico).sort((a, b) => b[1] - a[1])
      .map(([rotulo, valor]) => ({rotulo, valor})), v => String(v));

  const selServico = document.getElementById("f-servico");
  Object.keys(porServico).sort().forEach(s => {
    const op = document.createElement("option"); op.value = s; op.textContent = s;
    selServico.appendChild(op);
  });
  renderizarTabela();

  document.getElementById("recomendacoes").innerHTML = dados.recomendacoes.map(rec => `
    <li><span class="sev sev-${rec.severidade}">${ROTULO[rec.severidade]}</span>
    <strong>${esc(rec.acao)}</strong>
    <div class="sub">${rec.recursos} recurso(s) · esforço ${esc(rec.esforco)}
    ${rec.economia_mensal_usd ? "· até " + moeda(rec.economia_mensal_usd) + "/mês" : ""}</div></li>`
  ).join("");

  document.getElementById("catalogo-sub").textContent =
    `${dados.checks.length} checks: custo, segurança e governança. ` +
    "Cada um documenta quando pode ser intencional (falso positivo).";
  const sevBase = pontos => pontos >= 80 ? "Crítica" : pontos >= 60 ? "Alta"
    : pontos >= 40 ? "Média" : pontos >= 20 ? "Baixa" : "Informativa";
  document.getElementById("catalogo").innerHTML = dados.checks.map(c => `
    <article class="check"><span class="tag">${esc(c.categoria)} · ${esc(c.servico)} · severidade-base ${sevBase(c.pontos_base)}</span>
    <h3>${esc(c.titulo)}</h3><p><code>${esc(c.id)}</code></p><p>${esc(c.descricao)}</p>
    <p><em>Pode ser intencional:</em> ${esc(c.falso_positivo)}</p></article>`).join("");
}

/* Hover animado com leve inclinação seguindo o cursor (assinatura Central Ops). */
if (!reduzMovimento && window.matchMedia("(hover: hover)").matches) {
  document.querySelectorAll(".card-hover").forEach(card => {
    card.addEventListener("mousemove", e => {
      const r = card.getBoundingClientRect();
      const x = (e.clientX - r.left) / r.width - 0.5;
      const y = (e.clientY - r.top) / r.height - 0.5;
      card.style.transform = `translateY(-5px) perspective(800px) rotateX(${(-y * 4).toFixed(2)}deg) rotateY(${(x * 4).toFixed(2)}deg)`;
    });
    card.addEventListener("mouseleave", () => { card.style.transform = ""; });
  });
}

document.getElementById("filtros").addEventListener("input", renderizarTabela);
document.getElementById("filtros").addEventListener("submit", e => e.preventDefault());

fetch("assets/demo-scan.json")
  .then(r => { if (!r.ok) throw new Error(r.status); return r.json(); })
  .then(json => { dados = json; renderizarTudo(); })
  .catch(() => {
    document.getElementById("aviso-carregamento").textContent =
      "Não consegui carregar os dados da demo. Se você abriu o arquivo direto do disco, " +
      "sirva a pasta com um servidor local (ex.: python3 -m http.server) ou rode `nuvemlimpa demo`.";
  });

fetch("iam-policy.json")
  .then(r => r.json())
  .then(p => { document.getElementById("politica").textContent = JSON.stringify(p, null, 2); })
  .catch(() => { document.getElementById("politica").textContent =
    "Veja docs/iam-policy.json no repositório."; });

document.getElementById("copiar-politica").addEventListener("click", async () => {
  const texto = document.getElementById("politica").textContent;
  if (!texto.trim().startsWith("{")) {
    document.getElementById("copiado").textContent =
      "A política ainda não carregou — tente de novo em instantes.";
    return;
  }
  try {
    await navigator.clipboard.writeText(texto);
    document.getElementById("copiado").textContent = "Copiada ✓";
  } catch {
    document.getElementById("copiado").textContent = "Selecione o texto e copie manualmente.";
  }
});
