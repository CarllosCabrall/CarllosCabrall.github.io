"""Domínio: entidades, enums e máquinas de estado (camada Model do MVC).

Regra central: alerta e ordem de serviço só mudam de status por transição
válida da máquina de estados — nunca por atribuição solta de um controller.
"""
from __future__ import annotations

from dataclasses import asdict, dataclass
from datetime import datetime, timezone
from enum import Enum


def agora_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


def parse_ts(valor: str) -> datetime:
    """Aceita ISO 8601 com 'Z' ou deslocamento; sem fuso, assume UTC."""
    texto = str(valor).strip().replace("Z", "+00:00")
    instante = datetime.fromisoformat(texto)
    if instante.tzinfo is None:
        instante = instante.replace(tzinfo=timezone.utc)
    return instante


class ErroDominio(ValueError):
    """Transição inválida ou regra de negócio violada (vira HTTP 409)."""


class NivelRisco(str, Enum):
    NORMAL = "normal"
    ATENCAO = "atencao"
    CRITICO = "critico"

    @classmethod
    def do_score(cls, score: float) -> "NivelRisco":
        if score >= 80:
            return cls.CRITICO
        if score >= 60:
            return cls.ATENCAO
        return cls.NORMAL


class Severidade(str, Enum):
    ATENCAO = "atencao"
    CRITICO = "critico"

    @property
    def peso(self) -> int:
        return 2 if self is Severidade.CRITICO else 1


class StatusAlerta(str, Enum):
    NOVO = "novo"
    RECONHECIDO = "reconhecido"
    EM_ATENDIMENTO = "em_atendimento"
    RESOLVIDO = "resolvido"
    DESCARTADO = "descartado"

    @property
    def aberto(self) -> bool:
        return self in (StatusAlerta.NOVO, StatusAlerta.RECONHECIDO, StatusAlerta.EM_ATENDIMENTO)


TRANSICOES_ALERTA: dict[StatusAlerta, set[StatusAlerta]] = {
    StatusAlerta.NOVO: {StatusAlerta.RECONHECIDO, StatusAlerta.EM_ATENDIMENTO,
                        StatusAlerta.RESOLVIDO, StatusAlerta.DESCARTADO},
    StatusAlerta.RECONHECIDO: {StatusAlerta.EM_ATENDIMENTO, StatusAlerta.RESOLVIDO,
                               StatusAlerta.DESCARTADO},
    StatusAlerta.EM_ATENDIMENTO: {StatusAlerta.RESOLVIDO, StatusAlerta.DESCARTADO},
    StatusAlerta.RESOLVIDO: set(),
    StatusAlerta.DESCARTADO: set(),
}


class StatusOrdem(str, Enum):
    ABERTA = "aberta"
    EM_EXECUCAO = "em_execucao"
    CONCLUIDA = "concluida"
    CANCELADA = "cancelada"

    @property
    def aberta(self) -> bool:
        return self in (StatusOrdem.ABERTA, StatusOrdem.EM_EXECUCAO)


TRANSICOES_ORDEM: dict[StatusOrdem, set[StatusOrdem]] = {
    StatusOrdem.ABERTA: {StatusOrdem.EM_EXECUCAO, StatusOrdem.CONCLUIDA, StatusOrdem.CANCELADA},
    StatusOrdem.EM_EXECUCAO: {StatusOrdem.CONCLUIDA, StatusOrdem.CANCELADA},
    StatusOrdem.CONCLUIDA: set(),
    StatusOrdem.CANCELADA: set(),
}


def validar_transicao_alerta(atual: StatusAlerta, novo: StatusAlerta) -> None:
    if novo not in TRANSICOES_ALERTA[atual]:
        raise ErroDominio(f"alerta em '{atual.value}' não pode ir para '{novo.value}'")


def validar_transicao_ordem(atual: StatusOrdem, novo: StatusOrdem) -> None:
    if novo not in TRANSICOES_ORDEM[atual]:
        raise ErroDominio(f"ordem em '{atual.value}' não pode ir para '{novo.value}'")


@dataclass
class Motor:
    id: str
    nome: str
    setor: str
    linha: str
    potencia_kw: float
    rotacao_nominal_rpm: int
    corrente_nominal_a: float
    criticidade: str = "media"
    cenario: str = "normal"
    ativo: bool = True

    def to_dict(self) -> dict:
        dados = asdict(self)
        dados["ativo"] = bool(self.ativo)
        return dados
