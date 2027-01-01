"""Cliente MQTT opcional (3.1.1, QoS 0) só com socket da biblioteca padrão.

O sistema roda e é testado sem broker: a ingestão aceita o mesmo payload
``state`` por função/API. Com um broker (ex.: Mosquitto do compose), este
módulo publica em ``motorvigia/ativos/{id}/state`` e
``motorvigia/ativos/{id}/commands`` e assina tópicos recebendo mensagens.
"""
from __future__ import annotations

import json
import socket
import struct

from .etl import topico_commands, topico_state


def _codificar_comprimento(valor: int) -> bytes:
    saida = bytearray()
    while True:
        byte = valor % 128
        valor //= 128
        if valor:
            byte |= 0x80
        saida.append(byte)
        if not valor:
            return bytes(saida)


def _codificar_texto(texto: str) -> bytes:
    bruto = texto.encode("utf-8")
    return struct.pack("!H", len(bruto)) + bruto


def pacote_connect(client_id: str, keepalive: int = 60) -> bytes:
    variavel = _codificar_texto("MQTT") + bytes([4, 0x02]) + struct.pack("!H", keepalive)
    corpo = variavel + _codificar_texto(client_id)
    return bytes([0x10]) + _codificar_comprimento(len(corpo)) + corpo


def pacote_publish(topico: str, payload: bytes) -> bytes:
    corpo = _codificar_texto(topico) + payload
    return bytes([0x30]) + _codificar_comprimento(len(corpo)) + corpo


def pacote_subscribe(topico: str, packet_id: int = 1) -> bytes:
    corpo = struct.pack("!H", packet_id) + _codificar_texto(topico) + bytes([0])
    return bytes([0x82]) + _codificar_comprimento(len(corpo)) + corpo


def _ler_exato(sock, quantidade: int) -> bytes:
    dados = b""
    while len(dados) < quantidade:
        parte = sock.recv(quantidade - len(dados))
        if not parte:
            raise ConnectionError("broker MQTT fechou a conexão")
        dados += parte
    return dados


def ler_pacote(sock) -> tuple[int, bytes]:
    """Lê um pacote MQTT: devolve (tipo, corpo)."""
    primeiro = _ler_exato(sock, 1)[0]
    multiplicador, comprimento = 1, 0
    while True:
        byte = _ler_exato(sock, 1)[0]
        comprimento += (byte & 0x7F) * multiplicador
        if not byte & 0x80:
            break
        multiplicador *= 128
    return primeiro >> 4, _ler_exato(sock, comprimento) if comprimento else b""


def decodificar_publish(corpo: bytes) -> tuple[str, bytes]:
    tamanho = struct.unpack("!H", corpo[:2])[0]
    topico = corpo[2:2 + tamanho].decode("utf-8")
    return topico, corpo[2 + tamanho:]


class ClienteMQTT:
    """Publicador/assinante mínimo; ``socket_factory`` permite mock nos testes."""

    def __init__(self, host: str = "localhost", porta: int = 1883,
                 client_id: str = "motorvigia", timeout: float = 5.0,
                 socket_factory=socket.create_connection):
        self.host, self.porta = host, porta
        self.client_id, self.timeout = client_id, timeout
        self.socket_factory = socket_factory

    def _conectar(self):
        try:
            sock = self.socket_factory((self.host, self.porta), timeout=self.timeout)
        except OSError as erro:
            raise ConnectionError(
                f"broker MQTT indisponível em {self.host}:{self.porta} ({erro});"
                " o MotorVigia funciona sem broker via API") from erro
        sock.sendall(pacote_connect(self.client_id))
        tipo, corpo = ler_pacote(sock)
        if tipo != 2 or len(corpo) < 2 or corpo[1] != 0:
            sock.close()
            raise ConnectionError("broker MQTT recusou a conexão (CONNACK inválido)")
        return sock

    def publicar(self, topico: str, payload: dict | bytes | str) -> None:
        if isinstance(payload, dict):
            bruto = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        elif isinstance(payload, str):
            bruto = payload.encode("utf-8")
        else:
            bruto = payload
        sock = self._conectar()
        try:
            sock.sendall(pacote_publish(topico, bruto))
            sock.sendall(bytes([0xE0, 0x00]))  # DISCONNECT
        finally:
            sock.close()

    def publicar_state(self, payload: dict) -> str:
        topico = topico_state(payload["ativoId"])
        self.publicar(topico, payload)
        return topico

    def publicar_comando(self, ativo_id: str, comando: str, payload: dict | None = None) -> str:
        topico = topico_commands(ativo_id)
        self.publicar(topico, {"comando": comando, "payload": payload or {}})
        return topico

    def receber_uma(self, topico: str) -> tuple[str, dict]:
        """Assina o tópico e devolve a primeira mensagem (uso em estudo/teste)."""
        sock = self._conectar()
        try:
            sock.sendall(pacote_subscribe(topico))
            while True:
                tipo, corpo = ler_pacote(sock)
                if tipo == 3:  # PUBLISH
                    recebido, bruto = decodificar_publish(corpo)
                    return recebido, json.loads(bruto.decode("utf-8"))
        finally:
            sock.close()
