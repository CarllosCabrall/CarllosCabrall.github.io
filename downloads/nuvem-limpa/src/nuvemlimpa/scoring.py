from __future__ import annotations

import math
from collections import Counter, defaultdict

from .models import ORDEM_SEVERIDADE, Finding
from .pricing import total_sem_dupla_contagem

# Pesos calibrados para a nota não zerar numa conta pequena com vários
# achados repetidos (o decaimento 1/sqrt(n) por check ajuda nisso).
PESO_NOTA = {"critica": 6, "alta": 3, "media": 1.2, "baixa": 0.3, "informativa": 0}


def severidade_de_pontos(pontos: int) -> str:
    if pontos >= 80:
        return "critica"
    if pontos >= 60:
        return "alta"
    if pontos >= 40:
        return "media"
    if pontos >= 20:
        return "baixa"
    return "informativa"


def pontuar(achado: Finding) -> Finding:
    breakdown = [{"fator": "base_do_check", "pontos": achado.pontos_base,
                  "motivo": "severidade-base do catálogo para este check"}]
    total = achado.pontos_base
    for f in achado.fatores:
        breakdown.append(f)
        total += f["pontos"]
    # Economia alta eleva achado de custo (fator visível, não mágico).
    if achado.categoria == "custo" and achado.economia_mensal_usd:
        v = achado.economia_mensal_usd
        extra = 10 if v >= 50 else 5 if v >= 20 else 2 if v >= 5 else 0
        if extra:
            breakdown.append({"fator": "custo", "pontos": extra,
                              "motivo": f"economia estimada de US$ {v:.2f}/mês"})
            total += extra
    achado.pontos = max(0, min(100, total))
    achado.score_breakdown = breakdown
    achado.severidade = severidade_de_pontos(achado.pontos)
    return achado


def nota_saude(achados: list[Finding], parcial: bool,
               sem_verificacao: bool = False) -> tuple[int, str, list[dict]]:
    if sem_verificacao:
        # Nada foi verificado (ex.: sem credencial): nota 100 seria mentira.
        return 0, "F", []
    ativos = [a for a in achados if not a.suprimido]
    por_check: dict[str, list[Finding]] = defaultdict(list)
    for a in ativos:
        por_check[a.check_id].append(a)
    desconto = 0.0
    detalhe = []
    for check_id, lista in sorted(por_check.items()):
        lista.sort(key=lambda a: -a.pontos)
        subtotal = 0.0
        for i, a in enumerate(lista, start=1):
            subtotal += PESO_NOTA[a.severidade] / math.sqrt(i)
        if subtotal:
            detalhe.append({"check_id": check_id, "achados": len(lista),
                            "desconto": round(subtotal, 1)})
        desconto += subtotal
    nota = max(0, round(100 - desconto))
    conceito = "A" if nota >= 90 else "B" if nota >= 75 else "C" if nota >= 60 else "D" if nota >= 40 else "F"
    if parcial and conceito == "A":
        conceito = "B"  # scan parcial nunca ganha A: algo não foi verificado
    return nota, conceito, detalhe


def ordenar(achados: list[Finding]) -> list[Finding]:
    return sorted(
        achados,
        key=lambda a: (ORDEM_SEVERIDADE[a.severidade], -a.pontos, -(a.economia_mensal_usd or 0)),
    )


def agrupar_recomendacoes(achados: list[Finding]) -> list[dict]:
    """Uma recomendação por ação (check), ordenada por impacto."""
    grupos: dict[str, list[Finding]] = defaultdict(list)
    for a in achados:
        if not a.suprimido:
            grupos[a.check_id].append(a)
    recs = []
    for check_id, lista in grupos.items():
        lista = ordenar(lista)
        topo = lista[0]
        recs.append({
            "check_id": check_id,
            "acao": topo.recomendacao,
            "categoria": topo.categoria,
            "severidade": topo.severidade,
            "pontos_max": topo.pontos,
            "esforco": ESFORCO.get(check_id, "medio"),
            "recursos": len(lista),
            "achados": [a.fingerprint for a in lista],
            "economia_mensal_usd": total_sem_dupla_contagem(lista),
            "_lista": lista,
        })
    recs.sort(key=lambda r: (ORDEM_SEVERIDADE[r["severidade"]], -r["pontos_max"],
                             -r["economia_mensal_usd"]))
    # Sem dupla contagem TAMBÉM entre recomendações: o mesmo recurso
    # (ex.: volume solto gp2) conta uma vez, na recomendação de maior
    # impacto; nas seguintes entra só o que ainda não foi contado.
    # Assim a soma das recomendações bate com o total do resumo.
    ja_contado: dict[str, float] = {}
    for rec in recs:
        lista = rec.pop("_lista")
        por_chave: dict[str, float] = {}
        solto = 0.0
        for a in lista:
            valor = a.economia_mensal_usd
            if not valor or valor < 0:
                continue
            if a.chave_economia:
                por_chave[a.chave_economia] = max(por_chave.get(a.chave_economia, 0.0), valor)
            else:
                solto += valor
        incremental = solto
        for chave, valor in por_chave.items():
            incremental += max(0.0, valor - ja_contado.get(chave, 0.0))
            ja_contado[chave] = max(ja_contado.get(chave, 0.0), valor)
        rec["economia_mensal_usd"] = round(incremental, 2)
    return recs


def resumo(achados: list[Finding], parcial: bool, cambio: float | None,
           cambio_data: str | None = None, sem_verificacao: bool = False) -> dict:
    ativos = [a for a in achados if not a.suprimido]
    contagem = Counter(a.severidade for a in ativos)
    nota, conceito, detalhe = nota_saude(achados, parcial, sem_verificacao)
    economia = total_sem_dupla_contagem(ativos)
    r = {
        "nota_saude": nota,
        "conceito": conceito,
        "nota_parcial": parcial,
        "sem_verificacao": sem_verificacao,
        "nota_detalhe": detalhe,
        "por_severidade": {s: contagem.get(s, 0) for s in
                           ["critica", "alta", "media", "baixa", "informativa"]},
        "por_categoria": dict(Counter(a.categoria for a in ativos)),
        "total_achados": len(ativos),
        "suprimidos": len(achados) - len(ativos),
        "economia_mensal_usd": economia,
        "economia_anual_usd": round(economia * 12, 2),
        "economia_confianca": "media",
        "economia_nota": ("Estimativa com premissas visíveis por achado; soma só o maior "
                          "valor por recurso (sem dupla contagem). Snapshot é teto. "
                          "Não é promessa nem fatura."),
    }
    if cambio:
        r["economia_mensal_brl"] = round(economia * cambio, 2)
        r["cambio_usd_brl"] = cambio
        if cambio_data:
            r["cambio_data"] = cambio_data
    return r


ESFORCO = {
    "SEG-SG-PORTA-SENSIVEL": "baixo", "SEG-SG-TUDO-ABERTO": "baixo",
    "SEG-SG-HTTP-ABERTO": "baixo", "SEG-S3-PUBLICO": "baixo",
    "SEG-IAM-SEM-MFA": "baixo", "SEG-RDS-PUBLICO": "medio",
    "SEG-RDS-SEM-BACKUP": "baixo", "GOV-SEM-PROTECAO-EXCLUSAO": "baixo",
    "CUSTO-EIP-LIVRE": "baixo", "CUSTO-EBS-SOLTO": "medio",
    "CUSTO-EBS-GP2": "baixo", "CUSTO-SNAPSHOT-ANTIGO": "baixo",
    "CUSTO-SNAPSHOT-ORFAO": "baixo", "CUSTO-EC2-PARADA": "medio",
    "CUSTO-RDS-PARADO": "medio", "CUSTO-S3-SEM-LIFECYCLE": "medio",
    "SEG-EBS-SEM-CRIPTO": "alto", "SEG-SNAPSHOT-SEM-CRIPTO": "medio",
    "SEG-RDS-SEM-CRIPTO": "alto", "SEG-S3-SEM-CRIPTO": "baixo",
    "SEG-S3-SEM-VERSIONAMENTO": "baixo", "SEG-IAM-CHAVE-ANTIGA": "medio",
    "SEG-EC2-IMDSV1": "medio", "GOV-SEM-TAGS": "baixo",
    "GOV-RDS-SEM-MULTIAZ": "alto", "GOV-REGIAO-INESPERADA": "alto",
}
