"""Persistência SQLite — padrão Repository.

Modelagem (medallion em escala de estudo, um banco só):

- ``motores``            cadastro de ativos (id natural ex. MOT-001, o mesmo
                         do tópico MQTT; hierarquia setor → linha → motor).
- ``bronze_leituras``    payload bruto exatamente como chegou (JSON) +
                         ``recebido_em``. Imutável: é a prova do que chegou.
- ``prata_leituras``     leitura limpa e tipada, PK (ativo_id, seq) para
                         deduplicação, flag ``qualidade`` (ok, atrasada,
                         fora-de-faixa). Índice (ativo_id, ts) p/ a tela.
- ``ouro_janelas``       agregação por janela (média/mín/máx/desvio por sinal,
                         score médio/máx): é o que KPI e gráfico leem.
- ``avaliacoes_risco``   histórico do score com versão do modelo e fatores.
- ``modelo_ml``          versão ativa, baseline e métricas do modelo.
- ``alertas``            ciclo de vida; sem DELETE, status muda e fica.
- ``ordens_servico``     ponte alerta → trabalho da manutenção, com SLA.
- ``comandos_dispositivo`` trilha de comandos (state/commands).
- ``auditoria``          quem fez o quê; nunca guarda segredo.

Evolução documentada: o mesmo desenho em PostgreSQL (schemas bronze/prata/
ouro) quando o volume deixar de ser simulado — ver docker-compose.yml.
Todas as consultas são parametrizadas (sem concatenação de SQL).
"""
from __future__ import annotations

import json
import os
import sqlite3
import threading
from contextlib import contextmanager

from .dominio import Motor, agora_iso

SCHEMA = """
CREATE TABLE IF NOT EXISTS motores (
    id TEXT PRIMARY KEY, nome TEXT NOT NULL, setor TEXT NOT NULL, linha TEXT NOT NULL,
    potencia_kw REAL NOT NULL, rotacao_nominal_rpm INTEGER NOT NULL,
    corrente_nominal_a REAL NOT NULL, criticidade TEXT NOT NULL DEFAULT 'media',
    cenario TEXT NOT NULL DEFAULT 'normal', ativo INTEGER NOT NULL DEFAULT 1
);
CREATE TABLE IF NOT EXISTS bronze_leituras (
    id INTEGER PRIMARY KEY AUTOINCREMENT, ativo_id TEXT, topico TEXT,
    payload_json TEXT NOT NULL, recebido_em TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS prata_leituras (
    ativo_id TEXT NOT NULL, seq INTEGER NOT NULL, ts TEXT NOT NULL,
    ligado INTEGER NOT NULL, vibracao_mm_s REAL NOT NULL, temperatura_c REAL NOT NULL,
    corrente_a REAL NOT NULL, rotacao_rpm REAL NOT NULL, horimetro_h REAL NOT NULL,
    qualidade TEXT NOT NULL DEFAULT 'ok',
    PRIMARY KEY (ativo_id, seq)
);
CREATE INDEX IF NOT EXISTS idx_prata_ativo_ts ON prata_leituras (ativo_id, ts DESC);
CREATE TABLE IF NOT EXISTS ouro_janelas (
    ativo_id TEXT NOT NULL, janela_inicio TEXT NOT NULL, janela_segundos INTEGER NOT NULL,
    qtd_leituras INTEGER NOT NULL, qtd_validas INTEGER NOT NULL,
    vibracao_media REAL, vibracao_min REAL, vibracao_max REAL, vibracao_desvio REAL,
    temperatura_media REAL, temperatura_min REAL, temperatura_max REAL, temperatura_desvio REAL,
    corrente_media REAL, corrente_min REAL, corrente_max REAL, corrente_desvio REAL,
    score_medio REAL, score_max REAL,
    PRIMARY KEY (ativo_id, janela_inicio, janela_segundos)
);
CREATE TABLE IF NOT EXISTS modelo_ml (
    versao TEXT PRIMARY KEY, algoritmo TEXT NOT NULL, treinado_em TEXT NOT NULL,
    baseline_json TEXT NOT NULL, metricas_json TEXT NOT NULL DEFAULT '{}',
    ativo INTEGER NOT NULL DEFAULT 1
);
CREATE TABLE IF NOT EXISTS avaliacoes_risco (
    id INTEGER PRIMARY KEY AUTOINCREMENT, ativo_id TEXT NOT NULL, ts TEXT NOT NULL,
    score REAL NOT NULL, nivel TEXT NOT NULL, modelo_versao TEXT NOT NULL,
    fatores_json TEXT NOT NULL DEFAULT '[]', features_json TEXT NOT NULL DEFAULT '{}'
);
CREATE INDEX IF NOT EXISTS idx_avaliacao_ativo_ts ON avaliacoes_risco (ativo_id, ts DESC);
CREATE TABLE IF NOT EXISTS alertas (
    id INTEGER PRIMARY KEY AUTOINCREMENT, ativo_id TEXT NOT NULL,
    severidade TEXT NOT NULL, causa_provavel TEXT NOT NULL, status TEXT NOT NULL,
    aberto_em TEXT NOT NULL, atualizado_em TEXT NOT NULL,
    reconhecido_em TEXT, resolvido_em TEXT, avaliacao_id INTEGER,
    ocorrencias INTEGER NOT NULL DEFAULT 1, score_max REAL NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS idx_alerta_ativo_status ON alertas (ativo_id, status);
CREATE TABLE IF NOT EXISTS ordens_servico (
    id INTEGER PRIMARY KEY AUTOINCREMENT, alerta_id INTEGER, ativo_id TEXT NOT NULL,
    responsavel TEXT, prioridade TEXT NOT NULL, prazo_sla TEXT, status TEXT NOT NULL,
    acao_realizada TEXT, aberta_em TEXT NOT NULL, fechada_em TEXT
);
CREATE TABLE IF NOT EXISTS comandos_dispositivo (
    id INTEGER PRIMARY KEY AUTOINCREMENT, ativo_id TEXT NOT NULL, comando TEXT NOT NULL,
    payload_json TEXT NOT NULL DEFAULT '{}', topico TEXT NOT NULL, status TEXT NOT NULL,
    emitido_em TEXT NOT NULL, ack_em TEXT
);
CREATE TABLE IF NOT EXISTS auditoria (
    id INTEGER PRIMARY KEY AUTOINCREMENT, acao TEXT NOT NULL, entidade TEXT NOT NULL,
    entidade_id TEXT, detalhe_json TEXT NOT NULL DEFAULT '{}', em TEXT NOT NULL
);
"""

MOTORES_PADRAO = [
    Motor("MOT-001", "Motor da extrusora", "Produção", "Linha 1", 55.0, 1780, 96.0, "alta", "normal"),
    Motor("MOT-002", "Motor da bomba de recalque", "Utilidades", "Linha 1", 22.0, 1765, 40.0, "media", "normal"),
    Motor("MOT-003", "Motor do compressor", "Utilidades", "Linha 2", 75.0, 1785, 132.0, "alta", "degradando"),
    Motor("MOT-004", "Motor da esteira principal", "Produção", "Linha 2", 15.0, 1750, 28.0, "media", "normal"),
    Motor("MOT-005", "Motor do exaustor", "Produção", "Linha 3", 30.0, 1770, 54.0, "baixa", "falha"),
    Motor("MOT-006", "Motor do misturador", "Produção", "Linha 3", 37.0, 1760, 66.0, "media", "normal"),
]


class Repositorio:
    """Repository único sobre SQLite (arquivo ou ':memory:' nos testes)."""

    def __init__(self, caminho: str = "dados/motorvigia.db"):
        if caminho != ":memory:":
            pasta = os.path.dirname(os.path.abspath(caminho))
            os.makedirs(pasta, exist_ok=True)
        self._conn = sqlite3.connect(caminho, check_same_thread=False)
        self._conn.row_factory = sqlite3.Row
        self._trava = threading.RLock()
        with self._trava:
            self._conn.executescript(SCHEMA)
            self._conn.commit()

    def fechar(self) -> None:
        with self._trava:
            self._conn.close()

    @contextmanager
    def _tx(self):
        with self._trava:
            try:
                yield self._conn
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise

    def _consultar(self, sql: str, params: tuple = ()) -> list[dict]:
        with self._trava:
            return [dict(linha) for linha in self._conn.execute(sql, params).fetchall()]

    def _um(self, sql: str, params: tuple = ()) -> dict | None:
        linhas = self._consultar(sql, params)
        return linhas[0] if linhas else None

    # --- motores -----------------------------------------------------------
    def semear_motores(self) -> int:
        criados = 0
        with self._tx() as conn:
            for motor in MOTORES_PADRAO:
                cur = conn.execute(
                    "INSERT OR IGNORE INTO motores VALUES (?,?,?,?,?,?,?,?,?,1)",
                    (motor.id, motor.nome, motor.setor, motor.linha, motor.potencia_kw,
                     motor.rotacao_nominal_rpm, motor.corrente_nominal_a,
                     motor.criticidade, motor.cenario),
                )
                criados += cur.rowcount
        return criados

    @staticmethod
    def _motor(linha: dict) -> Motor:
        return Motor(
            id=linha["id"], nome=linha["nome"], setor=linha["setor"], linha=linha["linha"],
            potencia_kw=linha["potencia_kw"], rotacao_nominal_rpm=linha["rotacao_nominal_rpm"],
            corrente_nominal_a=linha["corrente_nominal_a"], criticidade=linha["criticidade"],
            cenario=linha["cenario"], ativo=bool(linha["ativo"]),
        )

    def listar_motores(self) -> list[Motor]:
        return [self._motor(l) for l in self._consultar("SELECT * FROM motores ORDER BY id")]

    def obter_motor(self, ativo_id: str) -> Motor | None:
        linha = self._um("SELECT * FROM motores WHERE id = ?", (ativo_id,))
        return self._motor(linha) if linha else None

    def atualizar_cenario(self, ativo_id: str, cenario: str) -> None:
        with self._tx() as conn:
            conn.execute("UPDATE motores SET cenario = ? WHERE id = ?", (cenario, ativo_id))

    # --- telemetria bronze/prata/ouro --------------------------------------
    def inserir_bronze(self, ativo_id, topico, payload: dict, recebido_em: str) -> int:
        with self._tx() as conn:
            cur = conn.execute(
                "INSERT INTO bronze_leituras (ativo_id, topico, payload_json, recebido_em)"
                " VALUES (?,?,?,?)",
                (ativo_id, topico, json.dumps(payload, ensure_ascii=False), recebido_em),
            )
            return cur.lastrowid

    def inserir_prata(self, leitura: dict) -> bool:
        """False se (ativo_id, seq) já existia — deduplicação da ingestão."""
        with self._tx() as conn:
            cur = conn.execute(
                "INSERT OR IGNORE INTO prata_leituras VALUES (?,?,?,?,?,?,?,?,?,?)",
                (leitura["ativo_id"], leitura["seq"], leitura["ts"], int(leitura["ligado"]),
                 leitura["vibracao_mm_s"], leitura["temperatura_c"], leitura["corrente_a"],
                 leitura["rotacao_rpm"], leitura["horimetro_h"], leitura["qualidade"]),
            )
            return cur.rowcount > 0

    def max_seq(self, ativo_id: str) -> int:
        linha = self._um("SELECT COALESCE(MAX(seq),0) AS m FROM prata_leituras WHERE ativo_id = ?",
                         (ativo_id,))
        return int(linha["m"])

    def listar_prata(self, ativo_id: str, limite: int = 50,
                     apenas_validas: bool = False) -> list[dict]:
        filtro = " AND qualidade IN ('ok','atrasada')" if apenas_validas else ""
        linhas = self._consultar(
            f"SELECT * FROM prata_leituras WHERE ativo_id = ?{filtro} ORDER BY ts DESC, seq DESC LIMIT ?",
            (ativo_id, limite),
        )
        return list(reversed(linhas))  # ordem cronológica para quem consome

    def prata_no_intervalo(self, ativo_id: str, inicio: str, fim: str) -> list[dict]:
        return self._consultar(
            "SELECT * FROM prata_leituras WHERE ativo_id = ? AND ts >= ? AND ts < ? ORDER BY ts",
            (ativo_id, inicio, fim),
        )

    def upsert_ouro(self, janela: dict) -> None:
        colunas = list(janela.keys())
        with self._tx() as conn:
            conn.execute(
                f"INSERT OR REPLACE INTO ouro_janelas ({','.join(colunas)})"
                f" VALUES ({','.join('?' * len(colunas))})",
                tuple(janela[c] for c in colunas),
            )

    def listar_ouro(self, ativo_id: str, limite: int = 60) -> list[dict]:
        linhas = self._consultar(
            "SELECT * FROM ouro_janelas WHERE ativo_id = ? ORDER BY janela_inicio DESC LIMIT ?",
            (ativo_id, limite),
        )
        return list(reversed(linhas))

    # --- modelo e avaliações ----------------------------------------------
    def salvar_modelo(self, versao, algoritmo, baseline: dict, metricas: dict) -> None:
        with self._tx() as conn:
            conn.execute("UPDATE modelo_ml SET ativo = 0")
            conn.execute(
                "INSERT OR REPLACE INTO modelo_ml VALUES (?,?,?,?,?,1)",
                (versao, algoritmo, agora_iso(), json.dumps(baseline), json.dumps(metricas)),
            )

    def modelo_ativo(self) -> dict | None:
        linha = self._um("SELECT * FROM modelo_ml WHERE ativo = 1 ORDER BY treinado_em DESC LIMIT 1")
        if linha:
            linha["baseline"] = json.loads(linha.pop("baseline_json"))
            linha["metricas"] = json.loads(linha.pop("metricas_json"))
        return linha

    def inserir_avaliacao(self, ativo_id, ts, score, nivel, modelo_versao,
                          fatores: list, features: dict) -> int:
        with self._tx() as conn:
            cur = conn.execute(
                "INSERT INTO avaliacoes_risco (ativo_id, ts, score, nivel, modelo_versao,"
                " fatores_json, features_json) VALUES (?,?,?,?,?,?,?)",
                (ativo_id, ts, score, nivel, modelo_versao,
                 json.dumps(fatores, ensure_ascii=False), json.dumps(features)),
            )
            return cur.lastrowid

    def ultimas_avaliacoes(self, ativo_id: str, limite: int = 10) -> list[dict]:
        linhas = self._consultar(
            "SELECT * FROM avaliacoes_risco WHERE ativo_id = ? ORDER BY id DESC LIMIT ?",
            (ativo_id, limite),
        )
        for linha in linhas:
            linha["fatores"] = json.loads(linha.pop("fatores_json"))
            linha["features"] = json.loads(linha.pop("features_json"))
        return linhas

    def features_recentes(self, limite: int = 200) -> list[dict]:
        linhas = self._consultar(
            "SELECT features_json FROM avaliacoes_risco ORDER BY id DESC LIMIT ?", (limite,))
        return [json.loads(l["features_json"]) for l in linhas]

    # --- alertas ------------------------------------------------------------
    def criar_alerta(self, ativo_id, severidade, causa, avaliacao_id, score, aberto_em) -> int:
        with self._tx() as conn:
            cur = conn.execute(
                "INSERT INTO alertas (ativo_id, severidade, causa_provavel, status, aberto_em,"
                " atualizado_em, avaliacao_id, ocorrencias, score_max)"
                " VALUES (?,?,?,'novo',?,?,?,1,?)",
                (ativo_id, severidade, causa, aberto_em, aberto_em, avaliacao_id, score),
            )
            return cur.lastrowid

    def alerta_aberto(self, ativo_id: str) -> dict | None:
        return self._um(
            "SELECT * FROM alertas WHERE ativo_id = ?"
            " AND status IN ('novo','reconhecido','em_atendimento') ORDER BY id DESC LIMIT 1",
            (ativo_id,),
        )

    def obter_alerta(self, alerta_id: int) -> dict | None:
        return self._um("SELECT * FROM alertas WHERE id = ?", (alerta_id,))

    def listar_alertas(self, status: str | None = None, ativo_id: str | None = None) -> list[dict]:
        sql, params = "SELECT * FROM alertas WHERE 1=1", []
        if status:
            sql += " AND status = ?"; params.append(status)
        if ativo_id:
            sql += " AND ativo_id = ?"; params.append(ativo_id)
        return self._consultar(sql + " ORDER BY id DESC LIMIT 200", tuple(params))

    def atualizar_alerta(self, alerta_id: int, **campos) -> None:
        if not campos:
            return
        atribuicoes = ", ".join(f"{c} = ?" for c in campos)
        with self._tx() as conn:
            conn.execute(f"UPDATE alertas SET {atribuicoes} WHERE id = ?",
                         (*campos.values(), alerta_id))

    # --- ordens de serviço ---------------------------------------------------
    def criar_ordem(self, alerta_id, ativo_id, responsavel, prioridade, prazo_sla, aberta_em) -> int:
        with self._tx() as conn:
            cur = conn.execute(
                "INSERT INTO ordens_servico (alerta_id, ativo_id, responsavel, prioridade,"
                " prazo_sla, status, aberta_em) VALUES (?,?,?,?,?,'aberta',?)",
                (alerta_id, ativo_id, responsavel, prioridade, prazo_sla, aberta_em),
            )
            return cur.lastrowid

    def ordem_aberta_para_alerta(self, alerta_id: int) -> dict | None:
        return self._um(
            "SELECT * FROM ordens_servico WHERE alerta_id = ?"
            " AND status IN ('aberta','em_execucao') ORDER BY id DESC LIMIT 1", (alerta_id,))

    def obter_ordem(self, ordem_id: int) -> dict | None:
        return self._um("SELECT * FROM ordens_servico WHERE id = ?", (ordem_id,))

    def listar_ordens(self, status: str | None = None, ativo_id: str | None = None) -> list[dict]:
        sql, params = "SELECT * FROM ordens_servico WHERE 1=1", []
        if status:
            sql += " AND status = ?"; params.append(status)
        if ativo_id:
            sql += " AND ativo_id = ?"; params.append(ativo_id)
        return self._consultar(sql + " ORDER BY id DESC LIMIT 200", tuple(params))

    def atualizar_ordem(self, ordem_id: int, **campos) -> None:
        atribuicoes = ", ".join(f"{c} = ?" for c in campos)
        with self._tx() as conn:
            conn.execute(f"UPDATE ordens_servico SET {atribuicoes} WHERE id = ?",
                         (*campos.values(), ordem_id))

    # --- comandos, auditoria e contagens ------------------------------------
    def registrar_comando(self, ativo_id, comando, payload: dict, topico, status) -> int:
        with self._tx() as conn:
            cur = conn.execute(
                "INSERT INTO comandos_dispositivo (ativo_id, comando, payload_json, topico,"
                " status, emitido_em) VALUES (?,?,?,?,?,?)",
                (ativo_id, comando, json.dumps(payload, ensure_ascii=False), topico, status, agora_iso()),
            )
            return cur.lastrowid

    def auditar(self, acao, entidade, entidade_id, detalhe: dict) -> None:
        with self._tx() as conn:
            conn.execute(
                "INSERT INTO auditoria (acao, entidade, entidade_id, detalhe_json, em)"
                " VALUES (?,?,?,?,?)",
                (acao, entidade, str(entidade_id) if entidade_id is not None else None,
                 json.dumps(detalhe, ensure_ascii=False), agora_iso()),
            )

    def contagens(self) -> dict:
        tabelas = ["motores", "bronze_leituras", "prata_leituras", "ouro_janelas",
                   "avaliacoes_risco", "alertas", "ordens_servico"]
        resultado = {}
        for tabela in tabelas:
            resultado[tabela] = self._um(f"SELECT COUNT(*) AS n FROM {tabela}")["n"]
        resultado["prata_validas"] = self._um(
            "SELECT COUNT(*) AS n FROM prata_leituras WHERE qualidade IN ('ok','atrasada')")["n"]
        resultado["alertas_abertos"] = self._um(
            "SELECT COUNT(*) AS n FROM alertas WHERE status IN ('novo','reconhecido','em_atendimento')")["n"]
        resultado["alertas_criticos_abertos"] = self._um(
            "SELECT COUNT(*) AS n FROM alertas WHERE severidade = 'critico'"
            " AND status IN ('novo','reconhecido','em_atendimento')")["n"]
        resultado["ordens_abertas"] = self._um(
            "SELECT COUNT(*) AS n FROM ordens_servico WHERE status IN ('aberta','em_execucao')")["n"]
        return resultado

    def alertas_para_kpi(self) -> list[dict]:
        return self._consultar("SELECT * FROM alertas ORDER BY aberto_em")
