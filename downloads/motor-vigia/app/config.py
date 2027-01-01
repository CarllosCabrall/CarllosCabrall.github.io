"""Configuração por variáveis de ambiente e logs estruturados.

Segredos (token da API, senha de broker) só vêm do ambiente e nunca são
registrados em log: o formatador remove chaves sensíveis antes de emitir.
"""
from __future__ import annotations

import json
import logging
import os
import sys
from dataclasses import dataclass
from datetime import datetime, timezone

_CHAVES_SENSIVEIS = {"token", "senha", "password", "authorization", "api_key", "segredo"}


def _limpar(valor):
    if isinstance(valor, dict):
        return {
            k: ("***" if k.lower() in _CHAVES_SENSIVEIS else _limpar(v))
            for k, v in valor.items()
        }
    if isinstance(valor, (list, tuple)):
        return [_limpar(v) for v in valor]
    return valor


class FormatadorJson(logging.Formatter):
    """Uma linha JSON por evento: ts, nivel, logger, mensagem e contexto."""

    def format(self, record: logging.LogRecord) -> str:
        evento = {
            "ts": datetime.now(timezone.utc).isoformat(),
            "nivel": record.levelname,
            "logger": record.name,
            "mensagem": record.getMessage(),
        }
        contexto = getattr(record, "contexto", None)
        if contexto:
            evento["contexto"] = _limpar(contexto)
        if record.exc_info:
            evento["excecao"] = self.formatException(record.exc_info)
        return json.dumps(evento, ensure_ascii=False)


def configurar_logs(nivel: str = "INFO") -> None:
    handler = logging.StreamHandler(sys.stdout)
    handler.setFormatter(FormatadorJson())
    raiz = logging.getLogger("motorvigia")
    raiz.handlers = [handler]
    raiz.setLevel(getattr(logging, nivel.upper(), logging.INFO))
    raiz.propagate = False


def log_evento(logger: logging.Logger, nivel: int, mensagem: str, **contexto) -> None:
    logger.log(nivel, mensagem, extra={"contexto": contexto})


@dataclass(frozen=True)
class Config:
    banco: str = "dados/motorvigia.db"
    host: str = "127.0.0.1"
    porta: int = 8080
    api_token: str | None = None
    mqtt_host: str | None = None
    mqtt_porta: int = 1883
    simulacao_inicial: bool = False
    nivel_log: str = "INFO"

    @classmethod
    def do_ambiente(cls) -> "Config":
        return cls(
            banco=os.environ.get("MOTORVIGIA_DB", "dados/motorvigia.db"),
            host=os.environ.get("MOTORVIGIA_HOST", "127.0.0.1"),
            porta=int(os.environ.get("MOTORVIGIA_PORTA", os.environ.get("PORT", "8080"))),
            api_token=os.environ.get("MOTORVIGIA_API_TOKEN") or None,
            mqtt_host=os.environ.get("MOTORVIGIA_MQTT_HOST") or None,
            mqtt_porta=int(os.environ.get("MOTORVIGIA_MQTT_PORTA", "1883")),
            simulacao_inicial=os.environ.get("MOTORVIGIA_SIMULACAO_INICIAL", "0") == "1",
            nivel_log=os.environ.get("MOTORVIGIA_LOG_NIVEL", "INFO"),
        )
