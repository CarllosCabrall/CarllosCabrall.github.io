"""Motor de alertas: limiar sustentado, histerese, deduplicação, ciclo de vida.

- Sustentado: score precisa ficar no limiar por N avaliações seguidas —
  um pico de ruído não vira alerta e a equipe não aprende a ignorar.
- Deduplicação: um alerta aberto por motor; avaliação nova atualiza o
  existente (ocorrências, score máximo) e escala a severidade se piorar.
- Histerese: para resolver automaticamente, o score precisa cair abaixo
  de (limiar - margem) por M avaliações — sem vai-e-vem na borda.
- Observer (GoF): quem reage ao alerta (auditoria, ordem de serviço
  automática, log) assina os eventos sem o motor conhecer os detalhes.
"""
from __future__ import annotations

import logging
from datetime import datetime, timedelta, timezone

from .config import log_evento
from .dominio import Severidade, StatusAlerta, parse_ts, validar_transicao_alerta
from .repositorio import Repositorio

logger = logging.getLogger("motorvigia.alertas")

LIMIAR_ATENCAO = 60.0
LIMIAR_CRITICO = 80.0
MARGEM_HISTERESE = 15.0
AVALIACOES_SUSTENTADAS = 3
AVALIACOES_RECUPERACAO = 2
SLA_HORAS = {"critico": 4, "atencao": 24}
PRIORIDADE = {"critico": "alta", "atencao": "media"}


class ObservadorAuditoria:
    def __init__(self, repo: Repositorio):
        self.repo = repo

    def ao_evento(self, evento: dict) -> None:
        self.repo.auditar(f"alerta.{evento['tipo']}", "alerta", evento["alerta"]["id"],
                          {"ativo_id": evento["alerta"]["ativo_id"],
                           "severidade": evento["alerta"]["severidade"],
                           "score": evento.get("score")})


class ObservadorOrdemServico:
    """Alerta crítico abre ordem de serviço sozinho (se ainda não houver)."""

    def __init__(self, repo: Repositorio):
        self.repo = repo

    def ao_evento(self, evento: dict) -> None:
        alerta = evento["alerta"]
        if evento["tipo"] not in ("criado", "escalado") or alerta["severidade"] != "critico":
            return
        if self.repo.ordem_aberta_para_alerta(alerta["id"]):
            return
        aberta_em = parse_ts(alerta["aberto_em"])
        self.repo.criar_ordem(
            alerta_id=alerta["id"], ativo_id=alerta["ativo_id"], responsavel=None,
            prioridade=PRIORIDADE["critico"],
            prazo_sla=(aberta_em + timedelta(hours=SLA_HORAS["critico"])).isoformat(),
            aberta_em=alerta["aberto_em"],
        )


class ObservadorLog:
    def ao_evento(self, evento: dict) -> None:
        log_evento(logger, logging.WARNING if evento["tipo"] != "resolvido_automatico"
                   else logging.INFO,
                   f"alerta {evento['tipo']}",
                   alerta_id=evento["alerta"]["id"],
                   ativo_id=evento["alerta"]["ativo_id"],
                   severidade=evento["alerta"]["severidade"], score=evento.get("score"))


class MotorAlertas:
    def __init__(self, repo: Repositorio, observadores: list | None = None):
        self.repo = repo
        self.observadores = observadores if observadores is not None else [
            ObservadorAuditoria(repo), ObservadorOrdemServico(repo), ObservadorLog(),
        ]

    def _notificar(self, tipo: str, alerta: dict, score: float) -> None:
        evento = {"tipo": tipo, "alerta": alerta, "score": score}
        for observador in self.observadores:
            observador.ao_evento(evento)

    def _consecutivas(self, ativo_id: str, predicado) -> int:
        contagem = 0
        for avaliacao in self.repo.ultimas_avaliacoes(ativo_id, limite=50):
            if predicado(avaliacao["score"]):
                contagem += 1
            else:
                break
        return contagem

    def avaliar(self, ativo_id: str, avaliacao_id: int, score: float,
                fatores: list[str], ts: datetime) -> dict | None:
        """Aplica sustentação/histerese/dedup. A avaliação já está gravada."""
        aberto = self.repo.alerta_aberto(ativo_id)

        if aberto is not None:
            limiar = LIMIAR_CRITICO if aberto["severidade"] == "critico" else LIMIAR_ATENCAO
            recuperacao = self._consecutivas(
                ativo_id, lambda s: s < limiar - MARGEM_HISTERESE)
            if recuperacao >= AVALIACOES_RECUPERACAO:
                self.repo.atualizar_alerta(
                    aberto["id"], status=StatusAlerta.RESOLVIDO.value,
                    resolvido_em=ts.isoformat(), atualizado_em=ts.isoformat())
                resolvido = self.repo.obter_alerta(aberto["id"])
                self._notificar("resolvido_automatico", resolvido, score)
                return {"alerta": resolvido, "criado": False, "resolvido_automatico": True}

        # A severidade é a do score atual; abrir/escalar exige sustentação
        # nesse nível (score crítico isolado não abre alerta de atenção).
        severidade = None
        if score >= LIMIAR_CRITICO:
            if self._consecutivas(ativo_id, lambda s: s >= LIMIAR_CRITICO) >= AVALIACOES_SUSTENTADAS:
                severidade = Severidade.CRITICO
        elif score >= LIMIAR_ATENCAO:
            if self._consecutivas(ativo_id, lambda s: s >= LIMIAR_ATENCAO) >= AVALIACOES_SUSTENTADAS:
                severidade = Severidade.ATENCAO
        if severidade is None:
            return None

        causa = fatores[0] if fatores else "score de risco sustentado acima do limiar"
        if aberto is None:
            alerta_id = self.repo.criar_alerta(
                ativo_id, severidade.value, causa, avaliacao_id, score, ts.isoformat())
            alerta = self.repo.obter_alerta(alerta_id)
            self._notificar("criado", alerta, score)
            return {"alerta": alerta, "criado": True, "resolvido_automatico": False}

        # Deduplicação: atualiza o aberto; escala se a severidade piorou.
        escalou = severidade.peso > Severidade(aberto["severidade"]).peso
        self.repo.atualizar_alerta(
            aberto["id"],
            severidade=severidade.value if escalou else aberto["severidade"],
            causa_provavel=causa, atualizado_em=ts.isoformat(),
            ocorrencias=aberto["ocorrencias"] + 1,
            score_max=max(aberto["score_max"], score),
        )
        alerta = self.repo.obter_alerta(aberto["id"])
        self._notificar("escalado" if escalou else "atualizado", alerta, score)
        return {"alerta": alerta, "criado": False, "resolvido_automatico": False}

    def transicionar(self, alerta_id: int, novo_status: StatusAlerta,
                     quando: datetime | None = None) -> dict:
        alerta = self.repo.obter_alerta(alerta_id)
        if alerta is None:
            raise KeyError(f"alerta {alerta_id} não encontrado")
        validar_transicao_alerta(StatusAlerta(alerta["status"]), novo_status)
        instante = (quando or datetime.now(timezone.utc)).isoformat()
        campos = {"status": novo_status.value, "atualizado_em": instante}
        if novo_status is StatusAlerta.RECONHECIDO:
            campos["reconhecido_em"] = instante
        if novo_status in (StatusAlerta.RESOLVIDO, StatusAlerta.DESCARTADO):
            campos["resolvido_em"] = instante
        self.repo.atualizar_alerta(alerta_id, **campos)
        atualizado = self.repo.obter_alerta(alerta_id)
        self.repo.auditar(f"alerta.{novo_status.value}", "alerta", alerta_id,
                          {"ativo_id": alerta["ativo_id"]})
        return atualizado
