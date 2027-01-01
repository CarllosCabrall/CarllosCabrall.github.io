"""Entrada de linha de comando.

    python3 -m app                      # sobe a API (padrão)
    python3 -m app servir --porta 8080
    python3 -m app simular --cenario degradando --quantidade 12
    python3 -m app simular --motor MOT-003 --cenario falha
"""
from __future__ import annotations

import argparse
import json
import logging

from .api import criar_servidor
from .config import Config, configurar_logs, log_evento
from .servico import MotorVigiaService

logger = logging.getLogger("motorvigia")


def main() -> None:
    parser = argparse.ArgumentParser(prog="motorvigia",
                                     description="MotorVigia — telemetria simulada de motores")
    sub = parser.add_subparsers(dest="comando")
    servir = sub.add_parser("servir", help="sobe a API REST")
    servir.add_argument("--host")
    servir.add_argument("--porta", type=int)
    simular = sub.add_parser("simular", help="gera telemetria simulada e avalia")
    simular.add_argument("--cenario", choices=["normal", "degradando", "falha"])
    simular.add_argument("--motor")
    simular.add_argument("--quantidade", type=int, default=12)
    args = parser.parse_args()

    config = Config.do_ambiente()
    configurar_logs(config.nivel_log)
    servico = MotorVigiaService(caminho_banco=config.banco)

    if args.comando == "simular":
        resultado = servico.simular(cenario=args.cenario, motor_id=args.motor,
                                    quantidade=args.quantidade)
        print(json.dumps(resultado, ensure_ascii=False, indent=2))
        return

    if config.simulacao_inicial:
        servico.simular(quantidade=12)
        log_evento(logger, logging.INFO, "simulação inicial executada (telemetria simulada)")
    host = getattr(args, "host", None) or config.host
    porta = getattr(args, "porta", None) or config.porta
    servidor = criar_servidor(servico, host=host, porta=porta, api_token=config.api_token)
    log_evento(logger, logging.INFO, "API no ar", host=host, porta=porta,
               auth_por_token=bool(config.api_token), banco=config.banco)
    try:
        servidor.serve_forever()
    except KeyboardInterrupt:
        log_evento(logger, logging.INFO, "encerrando")
    finally:
        servidor.server_close()


if __name__ == "__main__":
    main()
