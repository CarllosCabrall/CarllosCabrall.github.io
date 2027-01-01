"""Camada de serviço: orquestra simulador → ETL → modelo → alertas → KPIs.

É a camada Model/negócio do MVC: a API (Controller) só traduz HTTP para
chamadas aqui, e as respostas JSON são a View. Nenhuma regra mora no handler.
"""
from __future__ import annotations

import logging
import statistics
import time
from datetime import datetime, timedelta, timezone

from .alertas import PRIORIDADE, SLA_HORAS, MotorAlertas
from .config import log_evento
from .dominio import (ErroDominio, NivelRisco, StatusAlerta, StatusOrdem,
                      agora_iso, parse_ts, validar_transicao_ordem)
from .etl import IngestaoETL, montar_features, topico_commands
from .modelo import ModeloAnomalia
from .repositorio import Repositorio
from .simulador import MotorSimulado, criar_cenario, criar_motor_simulado

logger = logging.getLogger("motorvigia.servico")


class MotorVigiaService:
    def __init__(self, repositorio: Repositorio | None = None,
                 caminho_banco: str = "dados/motorvigia.db"):
        self.repo = repositorio or Repositorio(caminho_banco)
        self.etl = IngestaoETL(self.repo)
        self.alertas = MotorAlertas(self.repo)
        self._simuladores: dict[str, MotorSimulado] = {}
        self._inicio = time.monotonic()
        self.repo.semear_motores()
        modelo_salvo = self.repo.modelo_ativo()
        if modelo_salvo:
            self.modelo = ModeloAnomalia(baseline=modelo_salvo["baseline"],
                                         versao=modelo_salvo["versao"])
        else:
            self.modelo = ModeloAnomalia()
            self.repo.salvar_modelo(self.modelo.versao, self.modelo.algoritmo,
                                    self.modelo.baseline,
                                    {"base": "cenários simulados rotulados",
                                     "observacao": "métrica de estudo, sem dado real"})

    # --- ingestão e avaliação ------------------------------------------------
    def ingerir_state(self, payload: dict, avaliar: bool = True,
                      recebido_em: datetime | None = None) -> dict:
        resultado = self.etl.ingerir(payload, recebido_em=recebido_em)
        if avaliar and resultado["status"] == "aceita" and resultado["qualidade"] in ("ok", "atrasada"):
            resultado["avaliacao"] = self.avaliar_motor(resultado["ativo_id"])
        return resultado

    def avaliar_motor(self, ativo_id: str) -> dict:
        motor = self.repo.obter_motor(ativo_id)
        if motor is None:
            raise KeyError(f"motor {ativo_id} não encontrado")
        leituras = self.repo.listar_prata(ativo_id, limite=12, apenas_validas=True)
        if not leituras:
            raise ErroDominio(f"motor {ativo_id} ainda não tem leituras válidas")
        features = montar_features(leituras, motor)
        pontuacao = self.modelo.pontuar(features)
        ts = parse_ts(leituras[-1]["ts"])
        avaliacao_id = self.repo.inserir_avaliacao(
            ativo_id, ts.isoformat(), pontuacao["score"],
            NivelRisco.do_score(pontuacao["score"]).value,
            pontuacao["modelo_versao"], pontuacao["fatores"], features)
        # Ouro da janela da última leitura já com o score agregado.
        self.etl.agregar_janela_da_leitura(ativo_id, ts)
        evento = self.alertas.avaliar(ativo_id, avaliacao_id, pontuacao["score"],
                                      pontuacao["fatores"], ts)
        return {
            "avaliacao_id": avaliacao_id, "ativo_id": ativo_id, "ts": ts.isoformat(),
            "score": pontuacao["score"], "nivel": NivelRisco.do_score(pontuacao["score"]).value,
            "modelo_versao": pontuacao["modelo_versao"], "fatores": pontuacao["fatores"],
            "features": features,
            "alerta": evento["alerta"] if evento else None,
            "alerta_criado": bool(evento and evento["criado"]),
        }

    # --- simulação -------------------------------------------------------------
    def _simulador(self, ativo_id: str, cenario: str | None) -> MotorSimulado:
        motor = self.repo.obter_motor(ativo_id)
        if motor is None:
            raise KeyError(f"motor {ativo_id} não encontrado")
        simulador = self._simuladores.get(ativo_id)
        if simulador is None:
            simulador = criar_motor_simulado(
                motor, cenario or motor.cenario, seq_inicial=self.repo.max_seq(ativo_id))
            self._simuladores[ativo_id] = simulador
        elif cenario and simulador.cenario.nome != criar_cenario(cenario).nome:
            simulador.trocar_cenario(cenario)
        if cenario:
            self.repo.atualizar_cenario(ativo_id, simulador.cenario.nome)
        return simulador

    def simular(self, cenario: str | None = None, motor_id: str | None = None,
                quantidade: int = 12, intervalo_segundos: float = 5.0,
                inicio: datetime | None = None) -> dict:
        """Gera telemetria simulada, ingere e avalia leitura a leitura."""
        if not 1 <= quantidade <= 500:
            raise ErroDominio("quantidade deve ficar entre 1 e 500")
        motores = [self.repo.obter_motor(motor_id)] if motor_id else self.repo.listar_motores()
        if motor_id and motores[0] is None:
            raise KeyError(f"motor {motor_id} não encontrado")
        base = inicio or datetime.now(timezone.utc)
        resumo = []
        for motor in motores:
            simulador = self._simulador(motor.id, cenario)
            aceitas, ultima = 0, None
            for i in range(quantidade):
                ts = base + timedelta(seconds=i * intervalo_segundos)
                payload = simulador.gerar(ts, intervalo_segundos)
                resultado = self.ingerir_state(payload, recebido_em=ts + timedelta(seconds=1))
                aceitas += 1 if resultado["status"] == "aceita" else 0
                ultima = resultado.get("avaliacao")
            resumo.append({
                "ativo_id": motor.id, "cenario": simulador.cenario.nome,
                "leituras_aceitas": aceitas,
                "score_final": ultima["score"] if ultima else None,
                "nivel_final": ultima["nivel"] if ultima else None,
                "alerta": ultima["alerta"] if ultima else None,
            })
        log_evento(logger, logging.INFO, "simulação executada",
                   cenario=cenario, quantidade=quantidade, motores=len(motores))
        return {"origem": "telemetria-simulada", "quantidade_por_motor": quantidade,
                "motores": resumo}

    # --- consultas ---------------------------------------------------------------
    def _resumo_motor(self, motor) -> dict:
        dados = motor.to_dict()
        avaliacoes = self.repo.ultimas_avaliacoes(motor.id, limite=1)
        leituras = self.repo.listar_prata(motor.id, limite=1, apenas_validas=True)
        alerta = self.repo.alerta_aberto(motor.id)
        dados["score_atual"] = avaliacoes[0]["score"] if avaliacoes else None
        dados["nivel_atual"] = avaliacoes[0]["nivel"] if avaliacoes else "sem-leitura"
        dados["modelo_versao"] = avaliacoes[0]["modelo_versao"] if avaliacoes else self.modelo.versao
        dados["ultima_leitura"] = leituras[-1] if leituras else None
        dados["alerta_aberto"] = alerta
        return dados

    def listar_motores(self) -> list[dict]:
        return [self._resumo_motor(m) for m in self.repo.listar_motores()]

    def detalhe_motor(self, ativo_id: str) -> dict:
        motor = self.repo.obter_motor(ativo_id)
        if motor is None:
            raise KeyError(f"motor {ativo_id} não encontrado")
        dados = self._resumo_motor(motor)
        dados["leituras_recentes"] = self.repo.listar_prata(ativo_id, limite=30)
        dados["janelas_ouro"] = self.repo.listar_ouro(ativo_id, limite=60)
        dados["avaliacoes_recentes"] = self.repo.ultimas_avaliacoes(ativo_id, limite=20)
        dados["alertas"] = self.repo.listar_alertas(ativo_id=ativo_id)
        dados["ordens"] = self.repo.listar_ordens(ativo_id=ativo_id)
        return dados

    def listar_alertas(self, status=None, ativo_id=None) -> list[dict]:
        return self.repo.listar_alertas(status=status, ativo_id=ativo_id)

    def listar_ordens(self, status=None, ativo_id=None) -> list[dict]:
        ordens = self.repo.listar_ordens(status=status, ativo_id=ativo_id)
        agora = datetime.now(timezone.utc)
        for ordem in ordens:
            ordem["vencida"] = bool(
                ordem["status"] in ("aberta", "em_execucao") and ordem["prazo_sla"]
                and parse_ts(ordem["prazo_sla"]) < agora)
        return ordens

    # --- alertas e ordens: ações --------------------------------------------------
    def transicionar_alerta(self, alerta_id: int, novo_status: str) -> dict:
        try:
            status = StatusAlerta(novo_status)
        except ValueError:
            raise ErroDominio(f"status de alerta desconhecido: {novo_status!r}") from None
        return self.alertas.transicionar(alerta_id, status)

    def abrir_ordem(self, ativo_id: str, alerta_id: int | None = None,
                    responsavel: str | None = None) -> dict:
        if self.repo.obter_motor(ativo_id) is None:
            raise KeyError(f"motor {ativo_id} não encontrado")
        severidade = "atencao"
        if alerta_id is not None:
            alerta = self.repo.obter_alerta(alerta_id)
            if alerta is None:
                raise KeyError(f"alerta {alerta_id} não encontrado")
            existente = self.repo.ordem_aberta_para_alerta(alerta_id)
            if existente:
                return existente
            severidade = alerta["severidade"]
        agora = datetime.now(timezone.utc)
        ordem_id = self.repo.criar_ordem(
            alerta_id, ativo_id, responsavel, PRIORIDADE[severidade],
            (agora + timedelta(hours=SLA_HORAS[severidade])).isoformat(), agora.isoformat())
        self.repo.auditar("ordem.aberta", "ordem_servico", ordem_id,
                          {"ativo_id": ativo_id, "alerta_id": alerta_id})
        return self.repo.obter_ordem(ordem_id)

    def transicionar_ordem(self, ordem_id: int, novo_status: str,
                           acao_realizada: str | None = None) -> dict:
        ordem = self.repo.obter_ordem(ordem_id)
        if ordem is None:
            raise KeyError(f"ordem {ordem_id} não encontrada")
        try:
            status = StatusOrdem(novo_status)
        except ValueError:
            raise ErroDominio(f"status de ordem desconhecido: {novo_status!r}") from None
        validar_transicao_ordem(StatusOrdem(ordem["status"]), status)
        campos = {"status": status.value}
        if status is StatusOrdem.CONCLUIDA:
            if not acao_realizada:
                raise ErroDominio("concluir a ordem exige registrar a ação realizada")
            campos.update(acao_realizada=acao_realizada, fechada_em=agora_iso())
        if status is StatusOrdem.CANCELADA:
            if not acao_realizada:
                raise ErroDominio("cancelar a ordem exige registrar o motivo")
            campos.update(acao_realizada=acao_realizada, fechada_em=agora_iso())
        self.repo.atualizar_ordem(ordem_id, **campos)
        self.repo.auditar(f"ordem.{status.value}", "ordem_servico", ordem_id,
                          {"ativo_id": ordem["ativo_id"]})
        return self.repo.obter_ordem(ordem_id)

    def registrar_comando(self, ativo_id: str, comando: str, payload: dict | None = None) -> dict:
        """Comando state/commands: registra a trilha; publicar no broker é opcional."""
        if self.repo.obter_motor(ativo_id) is None:
            raise KeyError(f"motor {ativo_id} não encontrado")
        if comando == "definir-cenario":
            cenario = (payload or {}).get("cenario")
            if not cenario:
                raise ErroDominio("comando definir-cenario exige payload.cenario")
            self._simulador(ativo_id, cenario)
        topico = topico_commands(ativo_id)
        comando_id = self.repo.registrar_comando(
            ativo_id, comando, payload or {}, topico, "registrado")
        self.repo.auditar("comando.emitido", "motor", ativo_id, {"comando": comando})
        return {"id": comando_id, "ativo_id": ativo_id, "comando": comando,
                "topico": topico, "status": "registrado",
                "observacao": "publicação MQTT opcional; sem broker, fica registrado"}

    # --- KPIs, modelo e saúde --------------------------------------------------------
    def kpis(self) -> dict:
        contagens = self.repo.contagens()
        motores = self.listar_motores()
        total = len(motores) or 1
        sem_critico = sum(1 for m in motores
                          if not (m["alerta_aberto"] and m["alerta_aberto"]["severidade"] == "critico"))
        scores = [m["score_atual"] for m in motores if m["score_atual"] is not None]
        alertas = self.repo.alertas_para_kpi()
        resolvidos = [a for a in alertas if a["resolvido_em"]]
        mttr_h = None
        if resolvidos:
            mttr_h = round(statistics.fmean(
                (parse_ts(a["resolvido_em"]) - parse_ts(a["aberto_em"])).total_seconds() / 3600
                for a in resolvidos), 2)
        aberturas = [parse_ts(a["aberto_em"]) for a in alertas]
        mtbf_h = None
        if len(aberturas) >= 2:
            intervalos = [(b - a).total_seconds() / 3600
                          for a, b in zip(aberturas, aberturas[1:])]
            mtbf_h = round(statistics.fmean(intervalos), 2)
        reconhecidos = [a for a in alertas if a["reconhecido_em"]]
        resposta_min = None
        if reconhecidos:
            resposta_min = round(statistics.fmean(
                (parse_ts(a["reconhecido_em"]) - parse_ts(a["aberto_em"])).total_seconds() / 60
                for a in reconhecidos), 1)
        bronze = contagens["bronze_leituras"] or 1
        return {
            "origem": "telemetria-simulada",
            "motores_total": len(motores),
            "disponibilidade_percentual": round(sem_critico / total * 100, 1),
            "score_medio": round(statistics.fmean(scores), 1) if scores else None,
            "score_maximo": max(scores) if scores else None,
            "alertas_abertos": contagens["alertas_abertos"],
            "alertas_criticos_abertos": contagens["alertas_criticos_abertos"],
            "ordens_abertas": contagens["ordens_abertas"],
            "ordens_vencidas": sum(1 for o in self.listar_ordens() if o["vencida"]),
            "mtbf_horas": mtbf_h, "mttr_horas": mttr_h,
            "tempo_medio_reconhecimento_min": resposta_min,
            "qualidade_dados_percentual": round(contagens["prata_validas"] / bronze * 100, 1),
            "camadas": {"bronze": contagens["bronze_leituras"],
                        "prata": contagens["prata_leituras"],
                        "ouro_janelas": contagens["ouro_janelas"],
                        "avaliacoes": contagens["avaliacoes_risco"]},
            "modelo": self.info_modelo(),
            "observacao": "KPIs calculados sobre telemetria simulada de estudo",
        }

    def info_modelo(self) -> dict:
        salvo = self.repo.modelo_ativo() or {}
        return {
            "versao": self.modelo.versao, "algoritmo": self.modelo.algoritmo,
            "treinado_em": salvo.get("treinado_em"), "metricas": salvo.get("metricas", {}),
            "drift": self.modelo.drift(self.repo.features_recentes(limite=200)),
        }

    def saude(self, auth_ativo: bool = False) -> dict:
        contagens = self.repo.contagens()
        return {
            "status": "ok", "servico": "motorvigia",
            "origem_dados": "telemetria-simulada",
            "banco": "sqlite", "modelo_versao": self.modelo.versao,
            "auth_por_token": auth_ativo,
            "uptime_segundos": round(time.monotonic() - self._inicio, 1),
            "motores": contagens["motores"], "alertas_abertos": contagens["alertas_abertos"],
        }
