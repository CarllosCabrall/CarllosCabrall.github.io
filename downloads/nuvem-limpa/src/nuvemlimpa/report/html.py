"""HTML autocontido: sem CDN, abre offline. Todo dado vindo da AWS é escapado."""
from __future__ import annotations

import html
import json

from ..models import ScanResult


def _m(v):
    return f"{v:,.2f}".replace(",", "X").replace(".", ",").replace("X", ".")


ROTULO = {"critica": "Crítica", "alta": "Alta", "media": "Média",
          "baixa": "Baixa", "informativa": "Informativa"}
COR = {"critica": "#ff5d73", "alta": "#ff9f43", "media": "#ffd166",
       "baixa": "#4cc9f0", "informativa": "#8b9bb4"}

CSS = """
*{box-sizing:border-box}body{margin:0;font-family:system-ui,-apple-system,'Segoe UI',sans-serif;
background:#070d1a;color:#e6eefc;line-height:1.55}
.wrap{max-width:1080px;margin:0 auto;padding:24px 18px 60px}
.banner{background:#3a2b00;border:1px solid #ffd166;color:#ffe9a8;padding:12px 16px;
border-radius:12px;margin-bottom:20px}
.banner.real{background:#2b0f16;border-color:#ff5d73;color:#ffc2cb}
h1{font-size:2rem;margin:.2em 0}.sub{color:#9db4d4}
.kpis{display:grid;grid-template-columns:repeat(auto-fit,minmax(200px,1fr));gap:14px;margin:22px 0}
.kpi{background:#0d1830;border:1px solid #1e3a5f;border-radius:16px;padding:18px;
transition:transform .25s,border-color .25s}
.kpi:hover{transform:translateY(-4px);border-color:#22d3ee}
.kpi b{font-size:1.9rem;display:block;font-variant-numeric:tabular-nums}
.kpi span{color:#9db4d4;font-size:.9rem}
.card{background:#0d1830;border:1px solid #1e3a5f;border-radius:16px;padding:18px;margin:14px 0}
.sev{display:inline-block;padding:2px 10px;border-radius:999px;font-size:.8rem;font-weight:700;
color:#07101f}
details{margin-top:8px}summary{cursor:pointer;color:#22d3ee}
code{background:#12233f;padding:1px 6px;border-radius:6px;word-break:break-all}
.ev{color:#c7d7f0;font-size:.92rem}
@media (prefers-reduced-motion:reduce){*{transition:none!important}}
:focus-visible{outline:3px solid #22d3ee;outline-offset:2px}
"""


def _e(valor) -> str:
    return html.escape(str(valor), quote=True)


def relatorio_html(r: ScanResult) -> str:
    demo = r.snapshot.modo == "demo"
    s = r.resumo
    banner = ("<div class='banner'><strong>Demonstração com dados fictícios</strong> — "
              "nenhum dado real de conta AWS.</div>" if demo else
              "<div class='banner real'><strong>Relatório da sua conta.</strong> "
              "Contém nomes/IDs de recursos: não publique sem revisar.</div>")
    erros = ""
    if r.snapshot.erros:
        itens = "".join(f"<li>{_e(e['erro'])}</li>" for e in r.snapshot.erros)
        erros = f"<div class='card'><h2>Não foi possível verificar</h2><ul>{itens}</ul></div>"
    recs = "".join(
        f"<li><span class='sev' style='background:{COR[rec['severidade']]}'>"
        f"{ROTULO[rec['severidade']]}</span> {_e(rec['acao'])} "
        f"<span class='ev'>({rec['recursos']} recurso(s), esforço {_e(rec['esforco'])}"
        + (f", até US$ {_m(rec['economia_mensal_usd'])}/mês" if rec["economia_mensal_usd"] else "")
        + ")</span></li>"
        for rec in r.recomendacoes)
    cards = []
    for a in r.achados:
        if a.suprimido:
            continue
        breakdown = "".join(
            f"<li>{_e(b['fator'])}: {b['pontos']:+d} — {_e(b['motivo'])}</li>"
            for b in a.score_breakdown)
        eco = ""
        if a.economia_mensal_usd:
            brl = f" · R$ {_m(a.economia_mensal_brl)}/mês" if a.economia_mensal_brl else ""
            eco = (f"<p>💰 Economia estimada: <strong>até US$ {_m(a.economia_mensal_usd)}/mês{brl}</strong> "
                   f"(confiança {_e(a.economia_confianca)})<br><span class='ev'>{_e(a.economia_formula)}</span></p>")
        cards.append(
            f"<article class='card'><span class='sev' style='background:{COR[a.severidade]}'>"
            f"{ROTULO[a.severidade]} · {a.pontos} pts</span> "
            f"<h3 style='display:inline'> {_e(a.titulo)}</h3>"
            f"<p class='ev'><code>{_e(a.check_id)}</code> · {_e(a.servico)} · "
            f"<code>{_e(a.recurso_nome)}</code> ({_e(a.recurso_id)}) · {_e(a.regiao)} · "
            f"fingerprint <code>{_e(a.fingerprint)}</code></p>"
            f"<p class='ev'>Evidência: <code>{_e(json.dumps(a.evidencia, ensure_ascii=False))}</code></p>"
            f"{eco}<p>{_e(a.recomendacao)}</p>"
            f"<details><summary>Por que esta severidade?</summary><ul>{breakdown}</ul></details>"
            f"</article>")
    suprimidos = [a for a in r.achados if a.suprimido]
    secao_suprimidos = ""
    if suprimidos:
        itens = "".join(
            f"<li><code>{_e(a.check_id)}</code> · <code>{_e(a.recurso_nome)}</code> · "
            f"fingerprint <code>{_e(a.fingerprint)}</code> — suprimido: "
            f"{_e(a.supressao_motivo)}</li>" for a in suprimidos)
        secao_suprimidos = (f"<section class='card'><h2>Achados suprimidos "
                            f"({len(suprimidos)})</h2><p class='ev'>Supressão justificada "
                            f"no config, com expiração. Eles não somem em silêncio:</p>"
                            f"<ul>{itens}</ul></section>")
    secao_resolvidos = ""
    if r.resolvidos:
        itens = "".join(
            f"<li><code>{_e(x.get('check_id'))}</code> · {_e(x.get('titulo'))} · "
            f"fingerprint <code>{_e(x.get('fingerprint'))}</code></li>"
            for x in r.resolvidos)
        secao_resolvidos = (f"<section class='card'><h2>Resolvidos desde o scan "
                            f"anterior ({len(r.resolvidos)})</h2><ul>{itens}</ul></section>")
    return f"""<!DOCTYPE html>
<html lang="pt-BR"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>NuvemLimpa — relatório{' (demo)' if demo else ''}</title><style>{CSS}</style></head>
<body><main class="wrap">{banner}
<h1>☁️ NuvemLimpa</h1>
<p class="sub">Scanner AWS somente leitura: ele aponta, quem decide é você. Nada foi alterado na conta.</p>
<section class="kpis">
<div class="kpi"><b>{s['nota_saude']}/100 · {s['conceito']}</b><span>nota de saúde{' (parcial)' if s['nota_parcial'] else ''} — indicador de conversa, não auditoria</span></div>
<div class="kpi"><b>US$ {_m(s['economia_mensal_usd'])}/mês</b><span>economia potencial estimada (até) · US$ {_m(s['economia_anual_usd'])}/ano</span></div>
<div class="kpi"><b>{s['por_severidade']['critica']} críticas</b><span>{s['total_achados']} achados no total</span></div>
<div class="kpi"><b>{r.snapshot.total_recursos}</b><span>recursos analisados · {_e(', '.join(r.snapshot.regioes))}</span></div>
</section>
<p class="sub">{_e(s['economia_nota'])}</p>
{erros}
<section class="card"><h2>Recomendações por impacto</h2><ol>{recs}</ol></section>
<h2>Achados</h2>{''.join(cards)}{secao_suprimidos}{secao_resolvidos}
<footer class="sub"><p>Limites: estimativa não é fatura; foto do momento; sem métricas de uso
nesta versão; não substitui AWS Config/Security Hub nem revisão profissional.</p></footer>
</main></body></html>
"""
