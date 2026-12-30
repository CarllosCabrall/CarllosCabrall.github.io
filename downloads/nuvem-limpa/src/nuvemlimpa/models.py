from __future__ import annotations

import hashlib
from dataclasses import asdict, dataclass, field
from datetime import UTC, datetime
from typing import Any

SEVERIDADES = ["critica", "alta", "media", "baixa", "informativa"]
ORDEM_SEVERIDADE = {s: i for i, s in enumerate(SEVERIDADES)}


def agora_iso() -> str:
    return datetime.now(UTC).isoformat(timespec="seconds")


def fingerprint(check_id: str, recurso_id: str, regiao: str) -> str:
    bruto = f"{check_id}|{recurso_id}|{regiao}".encode()
    return hashlib.sha256(bruto).hexdigest()[:12]


@dataclass
class Snapshot:
    """Recursos normalizados. Coletores e demo produzem exatamente este formato."""

    recursos: dict[str, list[dict[str, Any]]] = field(default_factory=dict)
    regioes: list[str] = field(default_factory=list)
    erros: list[dict[str, str]] = field(default_factory=list)
    modo: str = "real"  # real | demo
    referencia: str = field(default_factory=agora_iso)  # data-base p/ idades
    conta_id: str | None = None
    coletas_ok: int = 0  # seções de coleta que responderam (scan real)

    def lista(self, tipo: str) -> list[dict[str, Any]]:
        # Dado malformado (None, string...) não derruba o scan inteiro.
        return [r for r in self.recursos.get(tipo, []) if isinstance(r, dict)]

    @property
    def total_recursos(self) -> int:
        return sum(len(v) for v in self.recursos.values())

    @property
    def parcial(self) -> bool:
        return bool(self.erros)


@dataclass
class Finding:
    check_id: str
    titulo: str
    categoria: str  # custo | seguranca | governanca
    recurso_tipo: str
    recurso_id: str
    recurso_nome: str
    regiao: str
    evidencia: dict[str, Any]
    recomendacao: str
    servico: str = ""
    pontos_base: int = 0
    fatores: list[dict[str, Any]] = field(default_factory=list)
    pontos: int = 0
    severidade: str = "informativa"
    score_breakdown: list[dict[str, Any]] = field(default_factory=list)
    economia_mensal_usd: float | None = None
    economia_mensal_brl: float | None = None
    economia_confianca: str | None = None  # alta | media | qualitativa
    economia_formula: str | None = None
    economia_premissas: dict[str, Any] | None = None
    chave_economia: str | None = None  # anti-dupla-contagem: maior valor por chave
    status_diff: str | None = None  # novo | persistente
    suprimido: bool = False
    supressao_motivo: str | None = None
    # Distingue achados múltiplos no mesmo recurso (ex.: 2 chaves IAM do
    # mesmo usuário). Entra só no hash do fingerprint, nunca é exibido.
    identidade_extra: str = ""

    @property
    def fingerprint(self) -> str:
        # Porta/checks múltiplos no mesmo recurso: evidência estável entra no hash.
        extra = ""
        if "porta" in self.evidencia:
            extra = f"|porta={self.evidencia['porta']}"
        if self.identidade_extra:
            extra += f"|{self.identidade_extra}"
        return fingerprint(self.check_id + extra, self.recurso_id, self.regiao)

    def to_dict(self) -> dict[str, Any]:
        d = asdict(self)
        d["fingerprint"] = self.fingerprint
        d["recurso"] = {
            "tipo": self.recurso_tipo,
            "id": self.recurso_id,
            "nome": self.recurso_nome,
            "regiao": self.regiao,
            "servico": self.servico,
        }
        for k in ("recurso_tipo", "recurso_id", "recurso_nome", "regiao", "servico",
                  "pontos_base", "fatores", "chave_economia", "identidade_extra"):
            d.pop(k, None)
        return d


@dataclass
class ScanResult:
    snapshot: Snapshot
    achados: list[Finding]
    recomendacoes: list[dict[str, Any]]
    resumo: dict[str, Any]
    inicio: str
    fim: str
    resolvidos: list[dict[str, Any]] = field(default_factory=list)

    def to_dict(self) -> dict[str, Any]:
        from . import __version__

        scan: dict[str, Any] = {
            "inicio": self.inicio,
            "fim": self.fim,
            "modo": self.snapshot.modo,
            "regioes": self.snapshot.regioes,
            "parcial": self.snapshot.parcial,
            "erros": self.snapshot.erros,
            "recursos_analisados": self.snapshot.total_recursos,
            "coletas_ok": self.snapshot.coletas_ok,
            "referencia": self.snapshot.referencia,
        }
        if self.snapshot.conta_id:
            scan["conta_id"] = self.snapshot.conta_id
        return {
            "schema_version": "1.0",
            "ferramenta": {"nome": "NuvemLimpa", "versao": __version__},
            "scan": scan,
            "resumo": self.resumo,
            "achados": [a.to_dict() for a in self.achados if not a.suprimido],
            "suprimidos": [a.to_dict() for a in self.achados if a.suprimido],
            "resolvidos": self.resolvidos,
            "recomendacoes": self.recomendacoes,
        }
