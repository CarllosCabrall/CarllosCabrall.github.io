"""Alertas (sustentado/histerese/dedup/ciclo de vida) e ordens de serviço."""
import unittest
from datetime import datetime, timedelta, timezone
from unittest.mock import Mock

from app.alertas import MotorAlertas
from app.dominio import ErroDominio, NivelRisco
from app.repositorio import Repositorio
from app.servico import MotorVigiaService

BASE = datetime(2027, 1, 1, 12, 0, tzinfo=timezone.utc)


class CenarioAlertas(unittest.TestCase):
    def setUp(self):
        self.repo = Repositorio(":memory:")
        self.repo.semear_motores()
        self.observador = Mock()
        self.motor = MotorAlertas(self.repo, observadores=[self.observador])
        self.passo = 0

    def tearDown(self):
        self.repo.fechar()

    def avaliar(self, score, ativo="MOT-001"):
        self.passo += 1
        ts = BASE + timedelta(minutes=self.passo)
        avaliacao_id = self.repo.inserir_avaliacao(
            ativo, ts.isoformat(), score, NivelRisco.do_score(score).value,
            "zscore-v1.0.0", ["vibração alta"], {})
        return self.motor.avaliar(ativo, avaliacao_id, score, ["vibração alta"], ts)


class TestMotorAlertas(CenarioAlertas):
    def test_pico_isolado_nao_abre_alerta(self):
        self.assertIsNone(self.avaliar(95.0))
        self.assertIsNone(self.avaliar(95.0))
        self.assertEqual(self.repo.listar_alertas(), [])

    def test_terceira_avaliacao_sustentada_abre_critico(self):
        self.avaliar(95.0); self.avaliar(95.0)
        evento = self.avaliar(95.0)
        self.assertTrue(evento["criado"])
        self.assertEqual(evento["alerta"]["severidade"], "critico")
        self.observador.ao_evento.assert_called()
        self.assertEqual(self.observador.ao_evento.call_args[0][0]["tipo"], "criado")

    def test_deduplicacao_atualiza_em_vez_de_criar_outro(self):
        for _ in range(5):
            self.avaliar(95.0)
        alertas = self.repo.listar_alertas()
        self.assertEqual(len(alertas), 1)
        self.assertEqual(alertas[0]["ocorrencias"], 3)  # abriu na 3ª, atualizou 2x

    def test_escala_de_atencao_para_critico_sem_duplicar(self):
        for _ in range(3):
            self.avaliar(70.0)
        self.assertEqual(self.repo.listar_alertas()[0]["severidade"], "atencao")
        for _ in range(3):
            self.avaliar(95.0)
        alertas = self.repo.listar_alertas()
        self.assertEqual(len(alertas), 1)
        self.assertEqual(alertas[0]["severidade"], "critico")

    def test_histerese_nao_resolve_na_borda_e_resolve_abaixo_da_margem(self):
        for _ in range(3):
            self.avaliar(95.0)
        # 70 está abaixo do limiar crítico (80), mas acima de 80-15=65:
        # dentro da histerese, o alerta continua aberto.
        self.avaliar(70.0); self.avaliar(70.0)
        self.assertEqual(self.repo.listar_alertas()[0]["status"], "novo")
        # Abaixo da margem por 2 avaliações: resolve automaticamente.
        self.avaliar(40.0)
        self.assertEqual(self.repo.listar_alertas()[0]["status"], "novo")
        evento = self.avaliar(40.0)
        self.assertTrue(evento["resolvido_automatico"])
        self.assertEqual(self.repo.listar_alertas()[0]["status"], "resolvido")

    def test_ciclo_de_vida_e_transicao_invalida(self):
        for _ in range(3):
            self.avaliar(95.0)
        alerta_id = self.repo.listar_alertas()[0]["id"]
        servico = MotorVigiaService(repositorio=self.repo)
        self.assertEqual(servico.transicionar_alerta(alerta_id, "reconhecido")["status"],
                         "reconhecido")
        self.assertEqual(servico.transicionar_alerta(alerta_id, "em_atendimento")["status"],
                         "em_atendimento")
        self.assertEqual(servico.transicionar_alerta(alerta_id, "resolvido")["status"],
                         "resolvido")
        with self.assertRaises(ErroDominio):
            servico.transicionar_alerta(alerta_id, "reconhecido")


class TestOrdensServico(unittest.TestCase):
    def setUp(self):
        self.servico = MotorVigiaService(repositorio=Repositorio(":memory:"))

    def test_alerta_critico_abre_ordem_automatica_com_sla(self):
        self.servico.simular(cenario="falha", motor_id="MOT-001", quantidade=6, inicio=BASE)
        ordens = self.servico.listar_ordens(ativo_id="MOT-001")
        self.assertEqual(len(ordens), 1)
        self.assertEqual((ordens[0]["prioridade"], ordens[0]["status"]), ("alta", "aberta"))
        self.assertIsNotNone(ordens[0]["prazo_sla"])

    def test_ordem_manual_nao_duplica_e_concluir_exige_acao(self):
        self.servico.simular(cenario="falha", motor_id="MOT-001", quantidade=6, inicio=BASE)
        alerta = self.servico.listar_alertas(ativo_id="MOT-001")[0]
        ordem = self.servico.abrir_ordem("MOT-001", alerta_id=alerta["id"],
                                         responsavel="equipe-manutencao")
        self.assertEqual(len(self.servico.listar_ordens(ativo_id="MOT-001")), 1)
        with self.assertRaises(ErroDominio):
            self.servico.transicionar_ordem(ordem["id"], "concluida")
        self.servico.transicionar_ordem(ordem["id"], "em_execucao")
        concluida = self.servico.transicionar_ordem(
            ordem["id"], "concluida", acao_realizada="rolamento substituído e teste ok")
        self.assertEqual(concluida["status"], "concluida")
        self.assertIsNotNone(concluida["fechada_em"])
        with self.assertRaises(ErroDominio):
            self.servico.transicionar_ordem(ordem["id"], "cancelada", acao_realizada="x")

    def test_simulacao_normal_nao_gera_alerta_nem_ordem(self):
        resumo = self.servico.simular(cenario="normal", motor_id="MOT-002",
                                      quantidade=12, inicio=BASE)
        self.assertLess(resumo["motores"][0]["score_final"], 60)
        self.assertEqual(self.servico.listar_alertas(ativo_id="MOT-002"), [])
        self.assertEqual(self.servico.listar_ordens(ativo_id="MOT-002"), [])

    def test_kpis_e_saude(self):
        self.servico.simular(quantidade=12, inicio=BASE)
        kpis = self.servico.kpis()
        self.assertEqual(kpis["motores_total"], 6)
        self.assertEqual(kpis["camadas"]["prata"], 72)
        self.assertGreaterEqual(kpis["alertas_criticos_abertos"], 2)
        self.assertEqual(kpis["modelo"]["versao"], "zscore-v1.0.0")
        self.assertEqual(self.servico.saude()["status"], "ok")


if __name__ == "__main__":
    unittest.main()
