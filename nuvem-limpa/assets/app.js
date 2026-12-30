"use strict";
/* NuvemLimpa — demo pública (redesign 2026-12-30).
   Vanilla JS, sem CDN e sem framework: os dados vêm embutidos em
   assets/demo-data.js (gerado de demo-scan.json) para a página funcionar
   offline e via file://. Se o embutido faltar, tenta buscar o JSON.
   Dados 100% fictícios; scanner somente leitura. */

const $ = (s, el) => (el || document).querySelector(s);
const $$ = (s, el) => Array.from((el || document).querySelectorAll(s));
const reduzMovimento = window.matchMedia("(prefers-reduced-motion: reduce)").matches;

const SEV = {
  critica:     { rotulo: "Crítica",     cor: "#DC2626", def: "olhar primeiro" },
  alta:        { rotulo: "Alta",        cor: "#EA580C", def: "risco ou custo relevante" },
  media:       { rotulo: "Média",       cor: "#D97706", def: "vale corrigir" },
  baixa:       { rotulo: "Baixa",       cor: "#0284C7", def: "melhoria tranquila" },
  informativa: { rotulo: "Informativa", cor: "#64748B", def: "só para saber" },
};
const CAT = { custo: "Custo", seguranca: "Segurança", governanca: "Governança" };
const CAT_COR = { custo: "#059669", seguranca: "#7C3AED", governanca: "#0284C7" };
const ESFORCO = { baixo: "esforço baixo", medio: "esforço médio", alto: "esforço alto" };

function esc(s) {
  return String(s == null ? "" : s).replace(/[&<>"']/g, c =>
    ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
}
function usd(v) {
  return "US$ " + Number(v).toLocaleString("pt-BR",
    { minimumFractionDigits: 2, maximumFractionDigits: 2 });
}
function num(v, casas) {
  return Number(v).toLocaleString("pt-BR",
    { minimumFractionDigits: casas || 0, maximumFractionDigits: casas || 0 });
}

/* ---------- estado ---------- */
let D = null;                 // dados da demo
let checkPorId = {}, recPorCheck = {};
const estado = { severidade: "", categoria: "", servico: "", soEconomia: false,
                 busca: "", ordem: "impacto", modo: "grupo" };
let abaCatalogo = "seguranca", buscaCatalogo = "";

/* ---------- entrada ao rolar + contagem ---------- */
function observarReveals() {
  const els = $$(".reveal");
  if (reduzMovimento || !("IntersectionObserver" in window)) {
    els.forEach(e => e.classList.add("visivel")); return;
  }
  const io = new IntersectionObserver(es => es.forEach(e => {
    if (e.isIntersecting) { e.target.classList.add("visivel"); io.unobserve(e.target); }
  }), { threshold: 0.08 });
  els.forEach(e => io.observe(e));
  // rede de segurança: nada fica invisível se o observador falhar
  setTimeout(() => els.forEach(e => e.classList.add("visivel")), 3500);
}
function contar(el, alvo, formata, dur) {
  if (!el) return;
  if (reduzMovimento) { el.textContent = formata(alvo); return; }
  const t0 = performance.now();
  (function passo(t) {
    const p = Math.min(1, (t - t0) / (dur || 1100));
    const suave = 1 - Math.pow(1 - p, 3);
    el.textContent = formata(alvo * suave);
    if (p < 1) requestAnimationFrame(passo); else el.textContent = formata(alvo);
  })(t0);
}
function animarBarras(escopo) {
  $$(".barra-fill", escopo).forEach((b, i) => {
    const alvo = b.dataset.largura + "%";
    if (reduzMovimento) { b.style.width = alvo; return; }
    setTimeout(() => { b.style.width = alvo; }, 60 * i);
  });
}

/* ---------- painel-herói ---------- */
function preencherPainel() {
  const r = D.resumo, crit = r.por_severidade.critica;
  $("#nota-conceito").textContent = r.conceito;
  $("#eco-mes").textContent = usd(r.economia_mensal_usd) + "/mês";
  $("#eco-ano").textContent = usd(r.economia_mensal_usd * 12) + "/ano";
  $("#painel-frase").innerHTML =
    `Conta fictícia com nota <strong>${r.nota_saude}/100</strong>: ` +
    `<strong>${crit} riscos críticos</strong> de segurança e até ` +
    `<strong>${usd(r.economia_mensal_usd)}/mês</strong> de desperdício estimado ` +
    `em ${D.scan.recursos_analisados} recursos.`;
  // anel desenha + nota conta (valor final exato)
  const circ = 2 * Math.PI * 60;
  const anel = $("#anel-valor");
  requestAnimationFrame(() => {
    anel.style.strokeDashoffset = String(circ * (1 - r.nota_saude / 100));
  });
  contar($("#nota-num"), r.nota_saude, v => String(Math.round(v)), 1300);
  $("#alerta-criticos").addEventListener("click", () => aplicarChip("criticos"));
}

/* ---------- comece por aqui (top 3) ---------- */
function preencherTop3() {
  const top = D.recomendacoes.slice(0, 3);
  $("#top3").innerHTML = top.map((rec, i) => {
    const c = checkPorId[rec.check_id] || {};
    const eco = rec.economia_mensal_usd > 0
      ? `<span class="meta-tag verde">até ${usd(rec.economia_mensal_usd)}/mês</span>` : "";
    return `<li class="sobe" style="animation-delay:${i * 90}ms">
      <span class="num" aria-hidden="true">${i + 1}</span>
      <span class="badge ${rec.severidade}">${SEV[rec.severidade].rotulo}</span>
      <h3>${esc(c.titulo || rec.check_id)}</h3>
      <p>${esc(rec.acao)}</p>
      <div class="meta"><span class="meta-tag">${CAT[rec.categoria]}</span>
      <span class="meta-tag">${ESFORCO[rec.esforco] || rec.esforco}</span>${eco}</div>
    </li>`;
  }).join("");
}

/* ---------- gráficos clicáveis ---------- */
function preencherGraficos() {
  const r = D.resumo;
  // rosca de severidade (segmentos SVG + legenda-botão para teclado)
  const ordemSev = ["critica", "alta", "media", "baixa", "informativa"];
  const circ = 2 * Math.PI * 54;
  let acumulado = 0;
  $("#rosca").innerHTML = ordemSev.map(s => {
    const qtd = r.por_severidade[s] || 0;
    const trecho = qtd / r.total_achados * circ;
    const seg = `<circle cx="70" cy="70" r="54" stroke="${SEV[s].cor}"
      stroke-dasharray="${Math.max(trecho - 2, 0)} ${circ - trecho + 2}"
      stroke-dashoffset="${-acumulado}" data-sev="${s}">
      <title>${SEV[s].rotulo}: ${qtd} achados — clique para filtrar</title></circle>`;
    acumulado += trecho;
    return seg;
  }).join("");
  $$("#rosca circle").forEach(c =>
    c.addEventListener("click", () => { filtrarPor({ severidade: c.dataset.sev }); irParaAchados(); }));
  $("#legenda-severidade").innerHTML = ordemSev.map(s =>
    `<button type="button" data-sev="${s}" aria-label="Filtrar achados de severidade ${SEV[s].rotulo}">
       <span class="ponto" style="background:${SEV[s].cor}"></span>
       <span>${SEV[s].rotulo} <span class="def">· ${SEV[s].def}</span></span>
       <span class="qtd">${r.por_severidade[s]}</span></button>`).join("");
  $$("#legenda-severidade button").forEach(b =>
    b.addEventListener("click", () => { filtrarPor({ severidade: b.dataset.sev }); irParaAchados(); }));

  // economia por problema (rótulo em português, clique filtra a busca pelo check)
  const porCheck = {};
  D.achados.forEach(a => {
    if (a.economia_mensal_usd > 0)
      porCheck[a.check_id] = (porCheck[a.check_id] || 0) + a.economia_mensal_usd;
  });
  const linhasEco = Object.entries(porCheck).sort((a, b) => b[1] - a[1]);
  const maxEco = linhasEco.length ? linhasEco[0][1] : 1;
  $("#grafico-economia").innerHTML = linhasEco.map(([id, v]) => {
    const titulo = (checkPorId[id] || {}).titulo || id;
    const pct = v / r.economia_mensal_usd * 100;
    return `<button type="button" class="barra-linha" data-check="${esc(id)}"
        aria-label="Filtrar: ${esc(titulo)}, até ${usd(v)} por mês">
      <span class="barra-topo"><span class="barra-nome">${esc(titulo)}</span>
      <span class="barra-valor">${usd(v)} <small>(${num(pct, 0)}%)</small></span></span>
      <span class="barra-trilho" style="display:block"><span class="barra-fill" data-largura="${v / maxEco * 100}"
        style="display:block;background:linear-gradient(92deg,#059669,#0284C7)"></span></span></button>`;
  }).join("");
  $$("#grafico-economia button").forEach(b =>
    b.addEventListener("click", () => {
      filtrarPor({ busca: b.dataset.check }); irParaAchados();
    }));

  // achados por serviço
  const porServico = {};
  D.achados.forEach(a => {
    const s = a.recurso.servico;
    porServico[s] = (porServico[s] || 0) + 1;
  });
  const linhasSrv = Object.entries(porServico).sort((a, b) => b[1] - a[1]);
  const maxSrv = linhasSrv.length ? linhasSrv[0][1] : 1;
  $("#grafico-servico").innerHTML = linhasSrv.map(([s, qtd]) =>
    `<button type="button" class="barra-linha" data-servico="${esc(s)}"
        aria-label="Filtrar achados do serviço ${esc(s)}: ${qtd}">
      <span class="barra-topo"><span class="barra-nome">${esc(s)}</span>
      <span class="barra-valor">${qtd} achados</span></span>
      <span class="barra-trilho" style="display:block"><span class="barra-fill" data-largura="${qtd / maxSrv * 100}"
        style="display:block;background:linear-gradient(92deg,#0284C7,#7C3AED)"></span></span></button>`).join("");
  $$("#grafico-servico button").forEach(b =>
    b.addEventListener("click", () => { filtrarPor({ servico: b.dataset.servico }); irParaAchados(); }));

  // de onde vêm os descontos da nota (soma de nota_detalhe por categoria)
  const descontos = { seguranca: 0, custo: 0, governanca: 0 };
  r.nota_detalhe.forEach(n => {
    const cat = (checkPorId[n.check_id] || {}).categoria;
    if (cat in descontos) descontos[cat] += n.desconto;
  });
  const maxDesc = Math.max(...Object.values(descontos), 1);
  $("#descontos-nota").innerHTML = ["seguranca", "custo", "governanca"].map(cat =>
    `<div class="barra-linha" style="cursor:default">
      <span class="barra-topo"><span class="barra-nome">${CAT[cat]}</span>
      <span class="barra-valor">−${num(descontos[cat], 1)} pontos</span></span>
      <span class="barra-trilho" style="display:block"><span class="barra-fill" data-largura="${descontos[cat] / maxDesc * 100}"
        style="display:block;background:${CAT_COR[cat]}"></span></span></div>`).join("");
  animarBarras(document);
}
function irParaAchados() {
  $("#achados").scrollIntoView({ behavior: reduzMovimento ? "auto" : "smooth" });
}

/* ---------- evidência traduzida ---------- */
const ROTULO_EVID = {
  policy_publica: "Policy pública", acl_publica: "ACL pública",
  bloqueio_acesso_publico: "Bloqueio de acesso público ligado",
  porta: "Porta aberta", portas: "Portas abertas", origem: "Quem pode acessar",
  publicamente_acessivel: "Acessível publicamente", motor: "Motor do banco",
  chave_id_final: "Final da chave de acesso", idade_dias: "Idade (dias)",
  ultimo_uso_dias_atras: "Último uso (dias atrás)", nunca_usada: "Nunca foi usada",
  backup_retencao_dias: "Retenção de backup (dias)", tem_console: "Tem acesso ao console",
  mfa: "MFA (verificação em 2 etapas) ligado", criptografado: "Criptografado",
  criptografia_padrao: "Criptografia padrão do bucket",
  tamanho_gb: "Tamanho (GB)", estado: "Estado", tipo: "Tipo",
  tipo_snapshot: "Tipo de snapshot", instancia_origem: "Instância de origem",
  volume_origem: "Volume de origem", volume_existe: "O volume de origem ainda existe",
  parada_ha_dias: "Parada há (dias)", premissa_data: "Data usada como premissa",
  custo_residual_discos_usd_mes: "Custo residual dos discos (US$/mês)",
  nota: "Observação", ip_publico: "IP público", associado: "Associado a algum recurso",
  protecao_exclusao: "Proteção contra exclusão ligada", regiao: "Região do recurso",
  regioes_esperadas: "Regiões esperadas", http_tokens: "Tokens de metadados (IMDS)",
  lifecycle: "Regra de ciclo de vida", objetos: "Objetos no bucket",
  versionamento: "Versionamento", tags_faltando: "Tags que faltam",
  tags_presentes: "Tags presentes", multi_az: "Multi-AZ ligado",
};
const VALOR_EVID = {
  available: "disponível (solto, sem instância)", "in-use": "em uso",
  stopped: "parada", running: "ligada",
  optional: "opcional (aceita IMDSv1, o modo antigo)",
  "0.0.0.0/0": "0.0.0.0/0 (internet inteira)",
};
function valorEvid(chave, v) {
  if (v === null || v === undefined) return "nenhum(a)";
  if (typeof v === "boolean") return v ? "Sim" : "Não";
  if (Array.isArray(v)) return v.length ? v.join(", ") : "nenhuma";
  if (chave === "custo_residual_discos_usd_mes") return usd(v);
  if (chave === "objetos") return num(v);
  return VALOR_EVID[v] || String(v);
}
function evidenciaHtml(a) {
  const itens = Object.entries(a.evidencia || {}).map(([k, v]) =>
    `<li><span class="k">${esc(ROTULO_EVID[k] || k)}</span>
         <span class="v">${esc(valorEvid(k, v))}</span></li>`).join("");
  return `<ul class="evidencia">${itens}</ul>`;
}
function premissasHtml(p) {
  if (!p) return "";
  const linhas = [];
  if (p.gb) linhas.push(`tamanho considerado: ${num(p.gb)} GB`);
  if (p.tipo) linhas.push(`tipo: ${esc(p.tipo)}`);
  if (p.preco_gb_mes_usd) linhas.push(`preço de referência: US$ ${p.preco_gb_mes_usd}/GB-mês`);
  if (p.preco_hora_usd) linhas.push(`preço de referência: US$ ${p.preco_hora_usd}/hora × ${p.horas_mes} h/mês`);
  if (p.preco_gp2_usd) linhas.push(`gp2 US$ ${p.preco_gp2_usd}/GB-mês → gp3 US$ ${p.preco_gp3_usd}/GB-mês`);
  if (p.teto) linhas.push("valor é um teto (snapshot cobra só pelo dado incremental)");
  if (p.regiao_preco) linhas.push(`região do preço: ${esc(p.regiao_preco)}`);
  if (p.catalogo_versao) linhas.push(`catálogo de preços de ${esc(p.catalogo_versao)}`);
  return linhas.length ? `<p>Premissas: ${linhas.join("; ")}.</p>` : "";
}

/* ---------- detalhe traduzido do achado ---------- */
function detalheAchado(a) {
  const c = checkPorId[a.check_id] || {};
  const rec = recPorCheck[a.check_id] || {};
  const eco = a.economia_mensal_usd > 0
    ? `<p>Até <strong>${usd(a.economia_mensal_usd)}/mês</strong>
       (confiança ${esc(a.economia_confianca || "—")}).</p>
       <p>A conta: ${esc(a.economia_formula || "")}</p>${premissasHtml(a.economia_premissas)}
       <p>Estimativa com preço público de referência — não é fatura nem promessa.</p>`
    : `<p>Sem economia direta estimada: aqui o problema é risco ou organização,
       não desperdício medido em dinheiro.</p>`;
  const pontos = (a.score_breakdown || []).map(s =>
    `<li>${esc(s.motivo)}: <strong>${s.pontos > 0 ? "+" : ""}${s.pontos} pontos</strong></li>`).join("");
  return `<div class="blocos">
    <div class="bloco"><h4>O que encontramos</h4>
      <p><strong>${esc(a.titulo)}</strong></p>
      <p>Recurso fictício: <strong>${esc(a.recurso.nome)}</strong>
      (${esc(a.recurso.servico)} · ${esc(a.recurso.regiao)}).</p></div>
    <div class="bloco"><h4>Por que importa</h4><p>${esc(c.descricao || "")}</p></div>
    <div class="bloco"><h4>Evidência</h4>${evidenciaHtml(a)}</div>
    <div class="bloco"><h4>O que fazer (manual)</h4>
      <p>${esc(a.recomendacao)}</p>
      <p>${rec.esforco ? ESFORCO[rec.esforco] + ". " : ""}O NuvemLimpa não altera nada:
      quem decide e executa é você.</p></div>
    <div class="bloco"><h4>Conta da economia</h4>${eco}</div>
    <div class="bloco"><h4>Pode ser intencional?</h4><p>${esc(c.falso_positivo || "")}</p></div>
    <div class="bloco largo"><h4>Por que esta severidade</h4>
      <p><span class="badge ${a.severidade}">${SEV[a.severidade].rotulo}</span>
      ${SEV[a.severidade].def} · ${a.pontos} pontos de impacto.</p>
      <ul>${pontos}</ul></div>
  </div>
  <details class="tecnico"><summary>Detalhe técnico (JSON da evidência)</summary>
    <pre tabindex="0">${esc(JSON.stringify(
      { check_id: a.check_id, fingerprint: a.fingerprint, evidencia: a.evidencia },
      null, 2))}</pre></details>`;
}
function detalheGrupo(g) {
  const c = checkPorId[g.check_id] || {};
  const rec = recPorCheck[g.check_id] || {};
  const eco = g.economia > 0
    ? `<p>Soma dos achados deste grupo: até <strong>${usd(g.economia)}/mês</strong>.
       A conta de cada recurso está no detalhe dele, abaixo.</p>`
    : `<p>Sem economia direta estimada: aqui o problema é risco ou organização.</p>`;
  const recursos = g.achados.map((a, i) => `
    <li><span class="rec-nome"><strong>${esc(a.recurso.nome)}</strong>
        <span class="sub pequeno">(${esc(a.recurso.servico)} · ${esc(a.recurso.regiao)})</span></span>
      ${a.economia_mensal_usd > 0 ? `<span class="rec-eco">até ${usd(a.economia_mensal_usd)}/mês</span>` : ""}
      <button type="button" class="botao pequeno" data-recurso="${i}"
        aria-expanded="false">Ver detalhe</button></li>
    <li class="rec-detalhe" hidden style="display:block">${detalheAchado(a)}</li>`).join("");
  return `<div class="blocos">
    <div class="bloco"><h4>O que encontramos</h4>
      <p><strong>${esc(g.titulo)}</strong> em <strong>${g.achados.length} recursos</strong> fictícios.</p></div>
    <div class="bloco"><h4>Por que importa</h4><p>${esc(c.descricao || "")}</p></div>
    <div class="bloco"><h4>O que fazer (manual)</h4>
      <p>${esc(rec.acao || c.recomendacao || "")}</p>
      <p>${rec.esforco ? ESFORCO[rec.esforco] + ". " : ""}O NuvemLimpa não altera nada:
      quem decide e executa é você.</p></div>
    <div class="bloco"><h4>Pode ser intencional?</h4><p>${esc(c.falso_positivo || "")}</p></div>
    <div class="bloco largo"><h4>Conta da economia</h4>${eco}</div>
  </div>
  <ul class="grupo-recursos">${recursos}</ul>`;
}

/* ---------- filtros + lista ---------- */
const CHIPS = [
  { id: "todos", rotulo: "Todos", aplica: {} },
  { id: "criticos", rotulo: "Só críticos", aplica: { severidade: "critica" } },
  { id: "custo", rotulo: "Custo", aplica: { categoria: "custo" } },
  { id: "seguranca", rotulo: "Segurança", aplica: { categoria: "seguranca" } },
  { id: "governanca", rotulo: "Governança", aplica: { categoria: "governanca" } },
  { id: "economia", rotulo: "Com economia", aplica: { soEconomia: true } },
];
function contaChip(chip) {
  return D.achados.filter(a => passa(a, Object.assign(
    { severidade: "", categoria: "", servico: "", soEconomia: false, busca: "" },
    chip.aplica))).length;
}
function passa(a, f) {
  if (f.severidade && a.severidade !== f.severidade) return false;
  if (f.categoria && a.categoria !== f.categoria) return false;
  if (f.servico && a.recurso.servico !== f.servico) return false;
  if (f.soEconomia && !(a.economia_mensal_usd > 0)) return false;
  if (f.busca) {
    const alvo = (a.titulo + " " + a.check_id + " " + a.recurso.nome + " " +
      a.recurso.servico + " " + JSON.stringify(a.evidencia)).toLowerCase();
    if (!alvo.includes(f.busca.toLowerCase())) return false;
  }
  return true;
}
function chipAtivo() {
  const achado = CHIPS.find(chip =>
    (chip.aplica.severidade || "") === estado.severidade &&
    (chip.aplica.categoria || "") === estado.categoria &&
    Boolean(chip.aplica.soEconomia) === estado.soEconomia &&
    !estado.servico && !estado.busca);
  return achado ? achado.id : "";
}
function preencherChips() {
  $("#chips").innerHTML = CHIPS.map(chip =>
    `<button type="button" class="chip" data-chip="${chip.id}" aria-pressed="false">
       ${chip.rotulo} <span class="n">(${contaChip(chip)})</span></button>`).join("");
  $$("#chips .chip").forEach(b =>
    b.addEventListener("click", () => aplicarChip(b.dataset.chip)));
}
function sincronizarControles() {
  $("#f-severidade").value = estado.severidade;
  $("#f-categoria").value = estado.categoria;
  $("#f-servico").value = estado.servico;
  $("#f-busca").value = estado.busca;
  $("#f-ordem").value = estado.ordem;
  const ativo = chipAtivo();
  $$("#chips .chip").forEach(b =>
    b.setAttribute("aria-pressed", String(b.dataset.chip === ativo)));
  $("#modo-grupo").setAttribute("aria-pressed", String(estado.modo === "grupo"));
  $("#modo-todos").setAttribute("aria-pressed", String(estado.modo === "todos"));
}
function aplicarChip(id) {
  const chip = CHIPS.find(c => c.id === id) || CHIPS[0];
  Object.assign(estado, { severidade: "", categoria: "", servico: "",
                          soEconomia: false, busca: "" }, chip.aplica);
  sincronizarControles(); renderLista();
}
function filtrarPor(parcial) {
  Object.assign(estado, { severidade: "", categoria: "", servico: "",
                          soEconomia: false, busca: "" }, parcial);
  sincronizarControles(); renderLista();
}
function limparFiltros() { aplicarChip("todos"); }

function ordenar(lista) {
  const chave = estado.ordem === "economia"
    ? (x => [-(x.economia || x.economia_mensal_usd || 0), -(x.pontosMax || x.pontos || 0)])
    : (x => [-(x.pontosMax || x.pontos || 0), -(x.economia || x.economia_mensal_usd || 0)]);
  return lista.sort((a, b) => {
    const ka = chave(a), kb = chave(b);
    return ka[0] - kb[0] || ka[1] - kb[1];
  });
}
function linhaHtml(item, indice) {
  const eco = item.economia > 0
    ? `até ${usd(item.economia)}`
    : `<span class="sem">—</span>`;
  return `<article class="achado sobe" style="animation-delay:${Math.min(indice, 8) * 45}ms">
    <button type="button" class="achado-cabeca" aria-expanded="false"
      aria-label="${esc(item.titulo)}, severidade ${SEV[item.severidade].rotulo}. Abrir detalhe">
      <span class="badge ${item.severidade}">${SEV[item.severidade].rotulo}</span>
      <span class="achado-titulo">${esc(item.titulo)}
        <span class="meta-linha">${CAT[item.categoria]} · ${esc(item.check_id)}</span></span>
      <span class="achado-recurso">${item.recursoHtml}</span>
      <span class="achado-eco">${eco}</span>
      <span class="achado-seta" aria-hidden="true">
        <svg class="ic"><use href="#i-seta"/></svg></span>
    </button>
    <div class="achado-detalhe"><div><div class="detalhe-corpo">${item.detalhe}</div></div></div>
  </article>`;
}
function renderLista() {
  const filtrados = D.achados.filter(a => passa(a, estado));
  const ecoFiltro = filtrados.reduce((s, a) => s + (a.economia_mensal_usd || 0), 0);
  $("#contagem").innerHTML =
    `<strong>${filtrados.length} de ${D.resumo.total_achados} achados</strong>` +
    (ecoFiltro > 0 ? ` · até <strong>${usd(ecoFiltro)}/mês</strong> neste filtro` : "");
  $("#vazio").hidden = filtrados.length > 0;

  let itens;
  if (estado.modo === "grupo") {
    const grupos = {};
    filtrados.forEach(a => { (grupos[a.check_id] = grupos[a.check_id] || []).push(a); });
    itens = ordenar(Object.entries(grupos).map(([check_id, achados]) => {
      const pior = achados.reduce((m, a) => a.pontos > m.pontos ? a : m, achados[0]);
      return {
        check_id, achados, titulo: achados[0].titulo, categoria: achados[0].categoria,
        severidade: pior.severidade, pontosMax: pior.pontos,
        economia: achados.reduce((s, a) => s + (a.economia_mensal_usd || 0), 0),
        recursoHtml: achados.length > 1
          ? `<b>${achados.length} recursos</b> com este problema`
          : `<b>${esc(achados[0].recurso.nome)}</b> · ${esc(achados[0].recurso.servico)}`,
      };
    })).map(g => Object.assign(g, { detalhe: detalheGrupo(g) }));
  } else {
    itens = ordenar(filtrados.slice()).map(a => ({
      check_id: a.check_id, titulo: a.titulo, categoria: a.categoria,
      severidade: a.severidade, pontos: a.pontos,
      economia: a.economia_mensal_usd || 0,
      recursoHtml: `<b>${esc(a.recurso.nome)}</b> · ${esc(a.recurso.servico)} · ${esc(a.recurso.regiao)}`,
      detalhe: detalheAchado(a),
    }));
  }
  $("#lista-achados").innerHTML = itens.map(linhaHtml).join("");

  // expansão (delegação simples, com foco no detalhe ao abrir por teclado)
  $$("#lista-achados .achado-cabeca").forEach(btn => {
    btn.addEventListener("click", () => {
      const card = btn.closest(".achado");
      const aberto = card.classList.toggle("aberto");
      btn.setAttribute("aria-expanded", String(aberto));
    });
  });
  $$("#lista-achados [data-recurso]").forEach(btn => {
    btn.addEventListener("click", () => {
      const detalhe = btn.closest("li").nextElementSibling;
      const abrir = detalhe.hidden;
      detalhe.hidden = !abrir;
      btn.setAttribute("aria-expanded", String(abrir));
      btn.textContent = abrir ? "Fechar detalhe" : "Ver detalhe";
    });
  });
}
function ligarFiltros() {
  const servicos = Array.from(new Set(D.achados.map(a => a.recurso.servico))).sort();
  $("#f-servico").innerHTML = `<option value="">Todos</option>` +
    servicos.map(s => `<option value="${esc(s)}">${esc(s)}</option>`).join("");
  $("#f-busca").addEventListener("input", e => {
    estado.busca = e.target.value.trim(); sincronizarChipsSo(); renderLista();
  });
  $("#f-severidade").addEventListener("change", e => {
    estado.severidade = e.target.value; sincronizarChipsSo(); renderLista();
  });
  $("#f-categoria").addEventListener("change", e => {
    estado.categoria = e.target.value; sincronizarChipsSo(); renderLista();
  });
  $("#f-servico").addEventListener("change", e => {
    estado.servico = e.target.value; sincronizarChipsSo(); renderLista();
  });
  $("#f-ordem").addEventListener("change", e => {
    estado.ordem = e.target.value; renderLista();
  });
  $("#limpar-filtros").addEventListener("click", limparFiltros);
  $("#vazio-limpar").addEventListener("click", limparFiltros);
  $("#modo-grupo").addEventListener("click", () => {
    estado.modo = "grupo"; sincronizarControles(); renderLista();
  });
  $("#modo-todos").addEventListener("click", () => {
    estado.modo = "todos"; sincronizarControles(); renderLista();
  });
}
function sincronizarChipsSo() {
  const ativo = chipAtivo();
  $$("#chips .chip").forEach(b =>
    b.setAttribute("aria-pressed", String(b.dataset.chip === ativo)));
}

/* ---------- catálogo de checks em abas ---------- */
function preencherCatalogo() {
  const cats = ["seguranca", "custo", "governanca"];
  $("#abas-catalogo").innerHTML = cats.map(cat => {
    const n = D.checks.filter(c => c.categoria === cat).length;
    return `<button type="button" role="tab" data-aba="${cat}"
      aria-selected="${cat === abaCatalogo}">${CAT[cat]} <span class="n">(${n})</span></button>`;
  }).join("");
  const botoes = $$("#abas-catalogo button");
  botoes.forEach((b, i) => {
    b.addEventListener("click", () => { abaCatalogo = b.dataset.aba; renderCatalogo(); });
    b.addEventListener("keydown", e => {
      if (e.key !== "ArrowRight" && e.key !== "ArrowLeft") return;
      const prox = botoes[(i + (e.key === "ArrowRight" ? 1 : botoes.length - 1)) % botoes.length];
      abaCatalogo = prox.dataset.aba; renderCatalogo(); prox.focus();
    });
  });
  $("#busca-catalogo").addEventListener("input", e => {
    buscaCatalogo = e.target.value.trim().toLowerCase(); renderCatalogo();
  });
  renderCatalogo();
}
function renderCatalogo() {
  $$("#abas-catalogo button").forEach(b =>
    b.setAttribute("aria-selected", String(b.dataset.aba === abaCatalogo)));
  // busca atravessa as abas; sem busca, mostra a aba ativa
  const lista = D.checks.filter(c =>
    buscaCatalogo
      ? (c.titulo + " " + c.id + " " + c.servico + " " + c.descricao)
          .toLowerCase().includes(buscaCatalogo)
      : c.categoria === abaCatalogo);
  if (!lista.length) {
    $("#catalogo").innerHTML =
      `<div class="vazio"><p>Nenhuma regra com essa busca.</p></div>`;
    return;
  }
  $("#catalogo").innerHTML = `<div class="checks-grade">` + lista.map(c => `
    <article class="check-card">
      <button type="button" class="check-cabeca" aria-expanded="false"
        aria-label="${esc(c.titulo)}. Abrir explicação">
        <span class="tit">${esc(c.titulo)}
          <span class="meta-linha">${esc(c.servico)} · ${esc(c.id)}</span></span>
        <span class="cat-tag ${c.categoria}">${CAT[c.categoria]}</span>
        <span class="achado-seta" aria-hidden="true">
          <svg class="ic"><use href="#i-seta"/></svg></span>
      </button>
      <div class="check-detalhe"><div><div class="check-corpo">
        <p>${esc(c.descricao)}</p>
        <p><span class="rot">O que fazer (manual):</span> ${esc(c.recomendacao)}</p>
        <p><span class="rot">Pode ser intencional?</span> ${esc(c.falso_positivo)}</p>
      </div></div></div>
    </article>`).join("") + `</div>`;
  $$("#catalogo .check-cabeca").forEach(btn => {
    btn.addEventListener("click", () => {
      const card = btn.closest(".check-card");
      const aberto = card.classList.toggle("aberto");
      btn.setAttribute("aria-expanded", String(aberto));
    });
  });
}

/* ---------- política IAM ---------- */
function preencherPolitica(texto) {
  $("#politica").textContent = texto;
  $("#copiar-politica").addEventListener("click", async () => {
    const aviso = $("#copiado");
    try {
      await navigator.clipboard.writeText(texto);
      aviso.textContent = "Política copiada.";
    } catch (e) {
      // file:// ou navegador sem permissão: seleciona para copiar na mão
      const range = document.createRange();
      range.selectNodeContents($("#politica"));
      const sel = window.getSelection();
      sel.removeAllRanges(); sel.addRange(range);
      aviso.textContent = "Texto selecionado — copie com Ctrl+C.";
    }
    setTimeout(() => { aviso.textContent = ""; }, 4000);
  });
}

/* ---------- início ---------- */
function iniciar(dados, politica) {
  D = dados;
  D.checks.forEach(c => { checkPorId[c.id] = c; });
  D.recomendacoes.forEach(r => { recPorCheck[r.check_id] = r; });
  preencherPainel();
  preencherTop3();
  preencherGraficos();
  preencherChips();
  ligarFiltros();
  sincronizarControles();
  renderLista();
  preencherCatalogo();
  preencherPolitica(politica || "Política não carregada.");
  observarReveals();
}
document.addEventListener("DOMContentLoaded", () => {
  if (window.NUVEMLIMPA_DEMO) {
    iniciar(window.NUVEMLIMPA_DEMO, window.NUVEMLIMPA_POLICY);
    return;
  }
  // reserva: busca os JSON (só funciona servido por http, não em file://)
  const aviso = $("#aviso-carregamento");
  aviso.hidden = false;
  Promise.all([
    fetch("assets/demo-scan.json").then(r => r.json()),
    fetch("iam-policy.json").then(r => r.text()),
  ]).then(([dados, politica]) => { aviso.hidden = true; iniciar(dados, politica); })
    .catch(() => {
      aviso.textContent = "Não consegui carregar os dados da demonstração. " +
        "Resumo: conta fictícia com nota 40/100 (D), 3 achados críticos e " +
        "economia potencial estimada de até US$ 126,27/mês.";
    });
});
