"""Simulador de sensores com telemetria simulada (honesto: sem hardware).

Padrões GoF:
- Strategy: cada cenário (normal, degradando, falha) é uma estratégia
  intercambiável que calcula os sinais a partir do passo de degradação.
- Factory: ``criar_cenario`` / ``criar_motor_simulado`` montam os objetos
  a partir do nome, incluindo apelidos usados na arquitetura.

O payload gerado é exatamente o ``state`` publicado no tópico MQTT
``motorvigia/ativos/{id}/state`` e aceito pela ingestão via função/API.
"""
from __future__ import annotations

import random
from abc import ABC, abstractmethod
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone

from .dominio import Motor


class Cenario(ABC):
    nome: str = "normal"

    @abstractmethod
    def sinais(self, motor: Motor, passo: int, rng: random.Random) -> dict:
        """Devolve vibração, temperatura, corrente relativa e fator de rotação."""


class CenarioNormal(Cenario):
    nome = "normal"

    def sinais(self, motor, passo, rng):
        return {
            "vibracao": rng.gauss(2.2, 0.25),
            "temperatura": rng.gauss(62.0, 2.5),
            "corrente_relativa": rng.gauss(0.82, 0.03),
            "fator_rotacao": rng.gauss(1.0, 0.004),
        }


class CenarioDegradando(Cenario):
    """Desgaste progressivo: vibração sobe em rampa, temperatura acompanha."""

    nome = "degradando"

    def sinais(self, motor, passo, rng):
        progresso = min(1.0, passo * 0.09)
        return {
            "vibracao": 2.4 + 5.2 * progresso + rng.gauss(0, 0.2),
            "temperatura": 64.0 + 30.0 * progresso + rng.gauss(0, 1.5),
            "corrente_relativa": 0.85 + 0.35 * progresso + rng.gauss(0, 0.02),
            "fator_rotacao": 1.0 - 0.04 * progresso + rng.gauss(0, 0.004),
        }


class CenarioFalha(Cenario):
    nome = "falha"

    def sinais(self, motor, passo, rng):
        return {
            "vibracao": rng.gauss(9.8, 0.6),
            "temperatura": rng.gauss(105.0, 3.0),
            "corrente_relativa": rng.gauss(1.32, 0.04),
            "fator_rotacao": rng.gauss(0.92, 0.01),
        }


_APELIDOS = {
    "normal": CenarioNormal, "operacao-normal": CenarioNormal, "operacao_normal": CenarioNormal,
    "degradando": CenarioDegradando, "desgaste-rolamento": CenarioDegradando,
    "sobrecarga": CenarioDegradando, "superaquecimento": CenarioDegradando,
    "falha": CenarioFalha, "critico": CenarioFalha,
}

CENARIOS = ("normal", "degradando", "falha")


def criar_cenario(nome: str) -> Cenario:
    """Factory de estratégias de cenário."""
    classe = _APELIDOS.get(str(nome).strip().lower())
    if classe is None:
        raise ValueError(f"cenário desconhecido: {nome!r} (use {', '.join(CENARIOS)})")
    return classe()


@dataclass
class MotorSimulado:
    motor: Motor
    cenario: Cenario
    seq: int = 0
    passo: int = 0
    horimetro_h: float = 12480.0
    rng: random.Random = field(default_factory=lambda: random.Random(42))

    def trocar_cenario(self, nome: str) -> None:
        """Troca a Strategy mantendo seq/horímetro (como um comando MQTT faria)."""
        self.cenario = criar_cenario(nome)
        self.passo = 0

    def gerar(self, ts: datetime | None = None, intervalo_segundos: float = 5.0) -> dict:
        instante = ts or datetime.now(timezone.utc)
        self.seq += 1
        self.passo += 1
        self.horimetro_h += intervalo_segundos / 3600.0
        s = self.cenario.sinais(self.motor, self.passo, self.rng)
        return {
            "ativoId": self.motor.id,
            "ts": instante.isoformat(),
            "seq": self.seq,
            "ligado": True,
            "vibracaoMmS": round(max(0.0, s["vibracao"]), 3),
            "temperaturaC": round(s["temperatura"], 2),
            "correnteA": round(max(0.0, s["corrente_relativa"] * self.motor.corrente_nominal_a), 2),
            "rotacaoRpm": round(self.motor.rotacao_nominal_rpm * s["fator_rotacao"]),
            "horimetroH": round(self.horimetro_h, 3),
            "cenario": self.cenario.nome,
            "origem": "telemetria-simulada",
        }

    def gerar_serie(self, quantidade: int, inicio: datetime | None = None,
                    intervalo_segundos: float = 5.0) -> list[dict]:
        base = inicio or datetime.now(timezone.utc)
        return [
            self.gerar(base + timedelta(seconds=i * intervalo_segundos), intervalo_segundos)
            for i in range(quantidade)
        ]


def criar_motor_simulado(motor: Motor, cenario: str | None = None,
                         seq_inicial: int = 0, semente: int | None = None) -> MotorSimulado:
    """Factory: semente estável por motor para a simulação ser reproduzível."""
    if semente is None:
        semente = sum(motor.id.encode("utf-8")) * 7919
    return MotorSimulado(
        motor=motor,
        cenario=criar_cenario(cenario or motor.cenario),
        seq=seq_inicial,
        rng=random.Random(semente),
    )
