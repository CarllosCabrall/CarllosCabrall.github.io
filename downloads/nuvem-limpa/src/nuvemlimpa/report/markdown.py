from __future__ import annotations

from ..models import ScanResult


def _m(v):
    return f"{v:,.2f}".replace(",", "X").replace(".", ",").replace("X", ".")


ROTULO = {"critica": "Crítica", "alta": "Alta", "media": "Média",
          "baixa": "Baixa", "informativa": "Informativa"}


def _limpo(valor) -> str:
    """Dado vindo da AWS não vira Markdown/HTML ativo no relatório."""
    texto = str(valor).replace("\\", "\\\\").replace("`", "'")
    texto = texto.replace("<", "&lt;").replace(">", "&gt;")
    return " ".join(texto.splitlines())


def relatorio_markdown(r: ScanResult) -> str:
    demo = r.snapshot.modo == "demo"
    linhas = ["# NuvemLimpa — relatório" + (" (demonstração, dados fictícios)" if demo else ""), ""]
    if demo:
        linhas.append("> **Dados fictícios.** Nenhum dado real de conta AWS.")
    else:
        linhas.append("> Este relatório contém dados da sua conta; não publique sem revisar.")
    s = r.resumo
    linhas += ["",
               f"- **Nota de saúde:** {s['nota_saude']}/100 (conceito {s['conceito']})"
               + (" — parcial, algo não foi verificado" if s["nota_parcial"] else ""),
               f"- **Achados:** {s['total_achados']} "
               f"({s['por_severidade']['critica']} críticas, {s['por_severidade']['alta']} altas)",
               f"- **Economia potencial estimada:** até US$ {_m(s['economia_mensal_usd'])}/mês "
               f"(US$ {_m(s['economia_anual_usd'])}/ano). {s['economia_nota']}",
               f"- **Recursos analisados:** {r.snapshot.total_recursos} · "
               f"regiões: {', '.join(r.snapshot.regioes)}", ""]
    if r.snapshot.erros:
        linhas += ["## Não foi possível verificar", ""]
        linhas += [f"- {e['erro']}" for e in r.snapshot.erros] + [""]
    linhas += ["## Recomendações por impacto", ""]
    for i, rec in enumerate(r.recomendacoes, 1):
        eco = f" · até US$ {_m(rec['economia_mensal_usd'])}/mês" if rec["economia_mensal_usd"] else ""
        linhas.append(f"{i}. **[{ROTULO[rec['severidade']]}]** {rec['acao']} "
                      f"({rec['recursos']} recurso(s), esforço {rec['esforco']}{eco})")
    linhas += ["", "## Achados", ""]
    for a in r.achados:
        if a.suprimido:
            continue
        eco = f" · até US$ {_m(a.economia_mensal_usd)}/mês" if a.economia_mensal_usd else ""
        linhas.append(f"### [{ROTULO[a.severidade]} · {a.pontos} pts] {a.titulo} — `{_limpo(a.recurso_nome)}`{eco}")
        linhas.append(f"- Check `{a.check_id}` · {a.servico} · {_limpo(a.regiao)} · fingerprint `{a.fingerprint}`")
        linhas.append(f"- Evidência: `{_limpo(a.evidencia)}`")
        if a.economia_formula:
            linhas.append(f"- Economia: {a.economia_formula} (confiança {a.economia_confianca})")
        linhas.append(f"- Recomendação: {a.recomendacao}")
        linhas.append("")
    suprimidos = [a for a in r.achados if a.suprimido]
    if suprimidos:
        linhas += [f"## Achados suprimidos ({len(suprimidos)})", "",
                   "Supressão justificada no config, com expiração. "
                   "Eles não somem em silêncio:", ""]
        for a in suprimidos:
            linhas.append(f"- `{a.check_id}` · `{_limpo(a.recurso_nome)}` · "
                          f"fingerprint `{a.fingerprint}` — suprimido: "
                          f"{_limpo(a.supressao_motivo)}")
        linhas.append("")
    if r.resolvidos:
        linhas += [f"## Resolvidos desde o scan anterior ({len(r.resolvidos)})", ""]
        for x in r.resolvidos:
            linhas.append(f"- `{x.get('check_id')}` · {_limpo(x.get('titulo'))} · "
                          f"fingerprint `{x.get('fingerprint')}`")
        linhas.append("")
    linhas.append("_O NuvemLimpa só lê e aponta. Nenhuma ação foi executada na conta._")
    return "\n".join(linhas) + "\n"
