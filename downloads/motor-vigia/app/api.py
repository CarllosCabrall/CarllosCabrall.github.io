"""API REST com http.server (Controller do MVC; JSON é a View).

Auth simples por token de ambiente: se ``MOTORVIGIA_API_TOKEN`` estiver
definido, toda rota (exceto ``GET /api/saude``) exige
``Authorization: Bearer <token>`` ou ``X-API-Key: <token>``.
Sem a variável, a API abre só para estudo local e a saúde avisa isso.
O token nunca aparece em log nem em resposta.
"""
from __future__ import annotations

import hmac
import json
import logging
import re
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

from .config import log_evento
from .dominio import ErroDominio
from .servico import MotorVigiaService

logger = logging.getLogger("motorvigia.api")
LIMITE_CORPO = 64 * 1024


def criar_servidor(servico: MotorVigiaService, host: str = "127.0.0.1",
                   porta: int = 8080, api_token: str | None = None) -> ThreadingHTTPServer:
    class Manipulador(BaseHTTPRequestHandler):
        server_version = "MotorVigia/1.0"
        protocol_version = "HTTP/1.1"

        def log_message(self, formato, *args):  # log próprio, estruturado
            log_evento(logger, logging.INFO, "requisicao",
                       metodo=self.command, caminho=urlparse(self.path).path)

        # --- utilidades -----------------------------------------------------
        def _responder(self, status: int, dados: dict) -> None:
            corpo = json.dumps(dados, ensure_ascii=False).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(corpo)))
            self.send_header("X-Content-Type-Options", "nosniff")
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header("Access-Control-Allow-Headers", "Authorization, Content-Type, X-API-Key")
            self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
            self.end_headers()
            self.wfile.write(corpo)

        def _erro(self, status: int, mensagem: str) -> None:
            self._responder(status, {"erro": mensagem})

        def _autorizado(self) -> bool:
            if not api_token:
                return True
            cabecalho = self.headers.get("Authorization", "")
            apresentado = cabecalho[7:] if cabecalho.startswith("Bearer ") else \
                self.headers.get("X-API-Key", "")
            return hmac.compare_digest(apresentado, api_token)

        def _corpo_json(self) -> dict:
            tamanho = int(self.headers.get("Content-Length") or 0)
            if tamanho > LIMITE_CORPO:
                raise ErroDominio("corpo da requisição acima do limite de 64 KiB")
            if tamanho == 0:
                return {}
            bruto = self.rfile.read(tamanho)
            try:
                dados = json.loads(bruto.decode("utf-8"))
            except (ValueError, UnicodeDecodeError):
                raise ErroDominio("corpo precisa ser JSON válido") from None
            if not isinstance(dados, dict):
                raise ErroDominio("corpo precisa ser um objeto JSON")
            return dados

        # --- roteamento -------------------------------------------------------
        def do_OPTIONS(self):
            self._responder(204, {})

        def do_GET(self):
            self._despachar("GET")

        def do_POST(self):
            self._despachar("POST")

        def _despachar(self, metodo: str) -> None:
            caminho = urlparse(self.path).path.rstrip("/") or "/"
            consulta = {k: v[0] for k, v in parse_qs(urlparse(self.path).query).items()}
            if caminho != "/api/saude" and not self._autorizado():
                return self._erro(401, "token de API ausente ou inválido")
            try:
                status, dados = self._rota(metodo, caminho, consulta)
                self._responder(status, dados)
            except KeyError as erro:
                self._erro(404, str(erro).strip("'"))
            except ErroDominio as erro:
                self._erro(409, str(erro))
            except ValueError as erro:
                self._erro(400, str(erro))
            except Exception:  # não vaza detalhe interno nem segredo
                logger.exception("erro interno na API")
                self._erro(500, "erro interno do servidor")

        def _rota(self, metodo: str, caminho: str, consulta: dict):
            corpo = self._corpo_json() if metodo == "POST" else {}
            m = re.fullmatch

            if metodo == "GET" and caminho == "/":
                return 200, {"servico": "MotorVigia",
                             "descricao": "monitoramento preditivo de motores (telemetria simulada)",
                             "rotas": ["/api/saude", "/api/motores", "/api/motores/{id}",
                                       "/api/alertas", "/api/ordens", "/api/kpis", "/api/modelo"]}
            if metodo == "GET" and caminho == "/api/saude":
                return 200, servico.saude(auth_ativo=bool(api_token))
            if metodo == "GET" and caminho == "/api/motores":
                return 200, {"motores": servico.listar_motores()}
            if metodo == "GET" and (g := m(r"/api/motores/([\w-]+)", caminho)):
                return 200, servico.detalhe_motor(g.group(1))
            if metodo == "GET" and caminho == "/api/alertas":
                return 200, {"alertas": servico.listar_alertas(
                    status=consulta.get("status"), ativo_id=consulta.get("ativo_id"))}
            if metodo == "GET" and caminho == "/api/ordens":
                return 200, {"ordens": servico.listar_ordens(
                    status=consulta.get("status"), ativo_id=consulta.get("ativo_id"))}
            if metodo == "GET" and caminho == "/api/kpis":
                return 200, servico.kpis()
            if metodo == "GET" and caminho == "/api/modelo":
                return 200, servico.info_modelo()

            if metodo == "POST" and caminho == "/api/simulacao":
                return 200, servico.simular(
                    cenario=corpo.get("cenario"), motor_id=corpo.get("motor_id"),
                    quantidade=int(corpo.get("quantidade", 12)),
                    intervalo_segundos=float(corpo.get("intervalo_segundos", 5)))
            if metodo == "POST" and caminho == "/api/ingestao/state":
                payload = corpo.get("payload", corpo)
                return 200, servico.ingerir_state(payload, avaliar=bool(corpo.get("avaliar", True)))
            if metodo == "POST" and (g := m(r"/api/motores/([\w-]+)/avaliacao", caminho)):
                return 200, servico.avaliar_motor(g.group(1))
            if metodo == "POST" and (g := m(r"/api/motores/([\w-]+)/comandos", caminho)):
                if not corpo.get("comando"):
                    raise ErroDominio("campo 'comando' é obrigatório")
                return 201, servico.registrar_comando(g.group(1), corpo["comando"],
                                                      corpo.get("payload"))
            acoes_alerta = {"reconhecer": "reconhecido", "atendimento": "em_atendimento",
                            "resolver": "resolvido", "descartar": "descartado"}
            if metodo == "POST" and (g := m(r"/api/alertas/(\d+)/(\w+)", caminho)):
                alerta_id, acao = int(g.group(1)), g.group(2)
                if acao == "ordem-servico":
                    alerta = servico.repo.obter_alerta(alerta_id)
                    if alerta is None:
                        raise KeyError(f"alerta {alerta_id} não encontrado")
                    return 201, servico.abrir_ordem(alerta["ativo_id"], alerta_id,
                                                    corpo.get("responsavel"))
                if acao in acoes_alerta:
                    return 200, servico.transicionar_alerta(alerta_id, acoes_alerta[acao])
            if metodo == "POST" and caminho == "/api/ordens":
                if not corpo.get("ativo_id"):
                    raise ErroDominio("campo 'ativo_id' é obrigatório")
                return 201, servico.abrir_ordem(corpo["ativo_id"], corpo.get("alerta_id"),
                                                corpo.get("responsavel"))
            acoes_ordem = {"iniciar": "em_execucao", "concluir": "concluida",
                           "cancelar": "cancelada"}
            if metodo == "POST" and (g := m(r"/api/ordens/(\d+)/(\w+)", caminho)):
                if g.group(2) in acoes_ordem:
                    return 200, servico.transicionar_ordem(
                        int(g.group(1)), acoes_ordem[g.group(2)],
                        corpo.get("acao_realizada") or corpo.get("motivo"))
            raise KeyError(f"rota não encontrada: {metodo} {caminho}")

    return ThreadingHTTPServer((host, porta), Manipulador)
