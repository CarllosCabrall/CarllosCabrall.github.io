from __future__ import annotations

import tomllib
from dataclasses import dataclass, field
from datetime import date
from pathlib import Path

PORTAS_SENSIVEIS_PADRAO = [22, 3389, 5432, 3306, 6379, 27017, 9200, 11211, 1433, 5900]


@dataclass
class Config:
    ec2_parada_dias: int = 7
    snapshot_antigo_dias: int = 90
    chave_iam_antiga_dias: int = 90
    backup_rds_minimo_dias: int = 7
    portas_sensiveis: list[int] = field(default_factory=lambda: list(PORTAS_SENSIVEIS_PADRAO))
    tags_obrigatorias: list[str] = field(default_factory=lambda: ["Owner", "Environment", "CostCenter"])
    regioes_esperadas: list[str] = field(default_factory=list)  # vazio = check desligado
    cambio_usd_brl: float | None = None
    cambio_data: str | None = None
    supressoes: list[dict] = field(default_factory=list)
    avisos: list[str] = field(default_factory=list)

    def _avisar(self, texto: str) -> None:
        if texto not in self.avisos:  # mesmo aviso uma vez só, mesmo com vários achados
            self.avisos.append(texto)

    def supressao_valida(self, fp: str, hoje: date) -> dict | None:
        for s in self.supressoes:
            if not isinstance(s, dict) or s.get("fingerprint") != fp:
                continue
            if not s.get("motivo") or not s.get("expira_em"):
                self._avisar(f"Supressão {fp} sem motivo/expiração: ignorada.")
                return None
            try:
                expira = date.fromisoformat(str(s["expira_em"]))
            except ValueError:
                self._avisar(f"Supressão {fp} com data inválida: ignorada.")
                return None
            if expira < hoje:
                self._avisar(f"Supressão {fp} expirada em {expira}: achado voltou a aparecer.")
                return None
            return s
        return None


def _erro(chave: str, esperado: str, valor) -> ValueError:
    return ValueError(f"config: '{chave}' deve ser {esperado} (recebido: {valor!r})")


def _inteiro(chave: str, valor) -> int:
    if isinstance(valor, bool) or not isinstance(valor, int) or valor < 0:
        raise _erro(chave, "um inteiro >= 0", valor)
    return valor


def _lista_str(chave: str, valor) -> list[str]:
    if not isinstance(valor, list) or not all(isinstance(v, str) and v for v in valor):
        raise _erro(chave, "uma lista de textos", valor)
    return list(valor)


def _portas(valor) -> list[int]:
    if (not isinstance(valor, list)
            or not all(isinstance(v, int) and not isinstance(v, bool) and 0 <= v <= 65535
                       for v in valor)):
        raise _erro("portas_sensiveis", "uma lista de portas (0-65535)", valor)
    return list(valor)


def carregar_config(caminho: str | None) -> Config:
    cfg = Config()
    if not caminho:
        return cfg
    dados = tomllib.loads(Path(caminho).read_text(encoding="utf-8"))
    lim = dados.get("limiares", {})
    if not isinstance(lim, dict):
        raise _erro("limiares", "uma tabela [limiares]", lim)
    for chave in ("ec2_parada_dias", "snapshot_antigo_dias", "chave_iam_antiga_dias",
                  "backup_rds_minimo_dias"):
        if chave in lim:
            setattr(cfg, chave, _inteiro(chave, lim[chave]))
    if "portas_sensiveis" in lim:
        cfg.portas_sensiveis = _portas(lim["portas_sensiveis"])
    gov = dados.get("governanca", {})
    if not isinstance(gov, dict):
        raise _erro("governanca", "uma tabela [governanca]", gov)
    if "tags_obrigatorias" in gov:
        cfg.tags_obrigatorias = _lista_str("tags_obrigatorias", gov["tags_obrigatorias"])
    if "regioes_esperadas" in gov:
        cfg.regioes_esperadas = _lista_str("regioes_esperadas", gov["regioes_esperadas"])
    eco = dados.get("economia", {})
    if not isinstance(eco, dict):
        raise _erro("economia", "uma tabela [economia]", eco)
    if "cambio_usd_brl" in eco:
        cambio = eco["cambio_usd_brl"]
        if isinstance(cambio, bool) or not isinstance(cambio, (int, float)) or cambio <= 0:
            raise _erro("cambio_usd_brl", "um número maior que zero", cambio)
        cfg.cambio_usd_brl = float(cambio)
        cfg.cambio_data = str(eco["cambio_data"]) if eco.get("cambio_data") else None
    supressoes = dados.get("supressoes", [])
    if not isinstance(supressoes, list) or not all(isinstance(x, dict) for x in supressoes):
        raise _erro("supressoes", "uma lista de tabelas [[supressoes]]", supressoes)
    cfg.supressoes = list(supressoes)
    return cfg
