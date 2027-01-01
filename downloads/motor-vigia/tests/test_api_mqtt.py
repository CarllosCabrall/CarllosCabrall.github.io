"""API REST (servidor real em porta efêmera, com token) e MQTT opcional (mock)."""
import json
import threading
import unittest
import urllib.error
import urllib.request
from unittest.mock import Mock

from app.api import criar_servidor
from app.etl import topico_commands, topico_state
from app.mqtt_cliente import ClienteMQTT, pacote_publish
from app.repositorio import Repositorio
from app.servico import MotorVigiaService

TOKEN = "token-de-teste"


class TestAPI(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.servico = MotorVigiaService(repositorio=Repositorio(":memory:"))
        cls.servidor = criar_servidor(cls.servico, porta=0, api_token=TOKEN)
        cls.porta = cls.servidor.server_address[1]
        cls.thread = threading.Thread(target=cls.servidor.serve_forever, daemon=True)
        cls.thread.start()

    @classmethod
    def tearDownClass(cls):
        cls.servidor.shutdown()
        cls.servidor.server_close()

    def chamar(self, metodo, caminho, corpo=None, token=TOKEN):
        dados = json.dumps(corpo).encode() if corpo is not None else None
        requisicao = urllib.request.Request(
            f"http://127.0.0.1:{self.porta}{caminho}", data=dados, method=metodo,
            headers={"Content-Type": "application/json",
                     **({"Authorization": f"Bearer {token}"} if token else {})})
        try:
            with urllib.request.urlopen(requisicao, timeout=5) as resposta:
                return resposta.status, json.loads(resposta.read())
        except urllib.error.HTTPError as erro:
            return erro.code, json.loads(erro.read())

    def test_saude_publica_e_rota_protegida_exige_token(self):
        status, saude = self.chamar("GET", "/api/saude", token=None)
        self.assertEqual((status, saude["status"]), (200, "ok"))
        self.assertTrue(saude["auth_por_token"])
        status, _ = self.chamar("GET", "/api/motores", token=None)
        self.assertEqual(status, 401)
        status, _ = self.chamar("GET", "/api/motores", token="errado")
        self.assertEqual(status, 401)

    def test_fluxo_simulacao_motores_alertas_ordens_kpis(self):
        status, simulacao = self.chamar("POST", "/api/simulacao",
                                        {"quantidade": 12})
        self.assertEqual(status, 200)
        self.assertEqual(simulacao["origem"], "telemetria-simulada")

        status, motores = self.chamar("GET", "/api/motores")
        self.assertEqual(len(motores["motores"]), 6)
        status, detalhe = self.chamar("GET", "/api/motores/MOT-003")
        self.assertEqual(status, 200)
        self.assertGreaterEqual(detalhe["score_atual"], 80)
        self.assertTrue(detalhe["janelas_ouro"])

        status, alertas = self.chamar("GET", "/api/alertas?status=novo")
        self.assertGreaterEqual(len(alertas["alertas"]), 2)
        alerta_id = alertas["alertas"][0]["id"]
        status, reconhecido = self.chamar("POST", f"/api/alertas/{alerta_id}/reconhecer", {})
        self.assertEqual(reconhecido["status"], "reconhecido")

        status, ordens = self.chamar("GET", "/api/ordens")
        self.assertGreaterEqual(len(ordens["ordens"]), 2)
        status, kpis = self.chamar("GET", "/api/kpis")
        self.assertEqual(kpis["motores_total"], 6)
        self.assertIn("drift", kpis["modelo"])

    def test_ingestao_state_e_avaliacao_e_comando(self):
        payload = {"ativoId": "MOT-002", "ts": "2027-01-01T15:00:00+00:00", "seq": 999,
                   "ligado": True, "vibracaoMmS": 2.1, "temperaturaC": 61.0,
                   "correnteA": 33.0, "rotacaoRpm": 1765, "horimetroH": 5000.0}
        status, resultado = self.chamar("POST", "/api/ingestao/state", payload)
        self.assertEqual((status, resultado["status"]), (200, "aceita"))
        self.assertIn("avaliacao", resultado)

        status, avaliacao = self.chamar("POST", "/api/motores/MOT-002/avaliacao", {})
        self.assertEqual(status, 200)
        self.assertEqual(avaliacao["modelo_versao"], "zscore-v1.0.0")

        status, comando = self.chamar("POST", "/api/motores/MOT-002/comandos",
                                      {"comando": "definir-cenario",
                                       "payload": {"cenario": "degradando"}})
        self.assertEqual(status, 201)
        self.assertEqual(comando["topico"], "motorvigia/ativos/MOT-002/commands")

    def test_404_e_erro_de_dominio(self):
        status, _ = self.chamar("GET", "/api/motores/MOT-999")
        self.assertEqual(status, 404)
        status, _ = self.chamar("POST", "/api/simulacao", {"cenario": "inexistente"})
        self.assertEqual(status, 400)


class SocketFalso:
    """Mock de socket: responde CONNACK e guarda tudo que foi enviado."""

    def __init__(self, respostas=b"\x20\x02\x00\x00"):
        self.enviado = b""
        self._respostas = respostas

    def sendall(self, dados):
        self.enviado += dados

    def recv(self, quantidade):
        parte, self._respostas = self._respostas[:quantidade], self._respostas[quantidade:]
        return parte

    def close(self):
        pass


class TestMQTT(unittest.TestCase):
    def test_topicos_state_e_commands(self):
        self.assertEqual(topico_state("MOT-014"), "motorvigia/ativos/MOT-014/state")
        self.assertEqual(topico_commands("MOT-014"), "motorvigia/ativos/MOT-014/commands")

    def test_publicar_state_sem_broker_real(self):
        falso = SocketFalso()
        fabrica = Mock(return_value=falso)
        cliente = ClienteMQTT(socket_factory=fabrica)
        topico = cliente.publicar_state({"ativoId": "MOT-001", "vibracaoMmS": 2.2})
        self.assertEqual(topico, "motorvigia/ativos/MOT-001/state")
        self.assertIn(b"motorvigia/ativos/MOT-001/state", falso.enviado)
        self.assertIn(b"vibracaoMmS", falso.enviado)

    def test_receber_uma_mensagem_assinada(self):
        publish = pacote_publish("motorvigia/ativos/MOT-001/state",
                                 json.dumps({"ativoId": "MOT-001", "seq": 1}).encode())
        falso = SocketFalso(respostas=b"\x20\x02\x00\x00" + b"\x90\x03\x00\x01\x00" + publish)
        cliente = ClienteMQTT(socket_factory=Mock(return_value=falso))
        topico, payload = cliente.receber_uma("motorvigia/ativos/+/state")
        self.assertEqual(topico, "motorvigia/ativos/MOT-001/state")
        self.assertEqual(payload["seq"], 1)

    def test_broker_indisponivel_erro_claro(self):
        cliente = ClienteMQTT(socket_factory=Mock(side_effect=OSError("recusado")))
        with self.assertRaises(ConnectionError):
            cliente.publicar_state({"ativoId": "MOT-001"})


if __name__ == "__main__":
    unittest.main()
