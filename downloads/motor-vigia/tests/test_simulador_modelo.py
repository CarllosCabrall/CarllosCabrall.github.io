"""Simulador (Strategy/Factory) e modelo de anomalia + drift."""
import statistics
import unittest
from datetime import datetime, timezone

from app.dominio import Motor
from app.modelo import ModeloAnomalia
from app.simulador import criar_cenario, criar_motor_simulado

MOTOR = Motor("MOT-001", "Teste", "Produção", "Linha 1", 55.0, 1780, 96.0)
INICIO = datetime(2027, 1, 1, 12, 0, tzinfo=timezone.utc)


def media(leituras, campo):
    return statistics.fmean(l[campo] for l in leituras)


class TestSimulador(unittest.TestCase):
    def test_payload_state_completo_e_seq_crescente(self):
        sim = criar_motor_simulado(MOTOR, "normal", semente=7)
        serie = sim.gerar_serie(5, inicio=INICIO)
        self.assertEqual([l["seq"] for l in serie], [1, 2, 3, 4, 5])
        for campo in ("ativoId", "ts", "ligado", "vibracaoMmS", "temperaturaC",
                      "correnteA", "rotacaoRpm", "horimetroH"):
            self.assertIn(campo, serie[0])
        self.assertEqual(serie[0]["origem"], "telemetria-simulada")

    def test_deterministico_com_mesma_semente(self):
        a = criar_motor_simulado(MOTOR, "normal", semente=7).gerar_serie(5, inicio=INICIO)
        b = criar_motor_simulado(MOTOR, "normal", semente=7).gerar_serie(5, inicio=INICIO)
        self.assertEqual(a, b)

    def test_cenarios_em_ordem_de_gravidade(self):
        normal = criar_motor_simulado(MOTOR, "normal", semente=7).gerar_serie(12, inicio=INICIO)
        degradando = criar_motor_simulado(MOTOR, "degradando", semente=7).gerar_serie(12, inicio=INICIO)
        falha = criar_motor_simulado(MOTOR, "falha", semente=7).gerar_serie(12, inicio=INICIO)
        self.assertLess(media(normal, "vibracaoMmS"), media(degradando, "vibracaoMmS"))
        self.assertLess(media(degradando, "vibracaoMmS"), media(falha, "vibracaoMmS"))
        self.assertLess(media(normal, "temperaturaC"), media(falha, "temperaturaC"))

    def test_degradando_sobe_em_rampa(self):
        serie = criar_motor_simulado(MOTOR, "degradando", semente=7).gerar_serie(12, inicio=INICIO)
        self.assertLess(media(serie[:3], "vibracaoMmS"), media(serie[-3:], "vibracaoMmS"))

    def test_factory_apelidos_e_cenario_invalido(self):
        self.assertEqual(criar_cenario("desgaste-rolamento").nome, "degradando")
        with self.assertRaises(ValueError):
            criar_cenario("explodindo")

    def test_trocar_cenario_mantem_seq(self):
        sim = criar_motor_simulado(MOTOR, "normal", semente=7)
        sim.gerar_serie(3, inicio=INICIO)
        sim.trocar_cenario("falha")
        self.assertEqual(sim.gerar(INICIO)["seq"], 4)


class TestModelo(unittest.TestCase):
    def setUp(self):
        self.modelo = ModeloAnomalia()

    def test_normal_pontua_baixo_e_falha_pontua_alto(self):
        normal = self.modelo.pontuar({"vibracao_mm_s": 2.2, "temperatura_c": 62.0,
                                      "corrente_relativa": 0.82, "vibracao_tendencia": 0.0,
                                      "temperatura_tendencia": 0.0})
        falha = self.modelo.pontuar({"vibracao_mm_s": 9.8, "temperatura_c": 105.0,
                                     "corrente_relativa": 1.32, "vibracao_tendencia": 0.1,
                                     "temperatura_tendencia": 0.5})
        self.assertLess(normal["score"], 40)
        self.assertGreaterEqual(falha["score"], 90)

    def test_score_tem_versao_e_fatores_explicaveis(self):
        resultado = self.modelo.pontuar({"vibracao_mm_s": 8.0, "temperatura_c": 90.0,
                                         "corrente_relativa": 1.1})
        self.assertEqual(resultado["modelo_versao"], "zscore-v1.0.0")
        self.assertTrue(any("vibração" in f for f in resultado["fatores"]))

    def test_treino_recalibra_baseline(self):
        amostras = [{"vibracao_mm_s": 3.0 + i * 0.01, "temperatura_c": 65.0,
                     "corrente_relativa": 0.85, "vibracao_tendencia": 0.0,
                     "temperatura_tendencia": 0.0} for i in range(10)]
        treinado = ModeloAnomalia.treinar(amostras, versao="zscore-v2.0.0")
        self.assertEqual(treinado.versao, "zscore-v2.0.0")
        self.assertAlmostEqual(treinado.baseline["vibracao_mm_s"]["media"], 3.045, places=2)
        with self.assertRaises(ValueError):
            ModeloAnomalia.treinar(amostras[:2], versao="x")

    def test_drift_detecta_distribuicao_deslocada(self):
        recentes = [{"vibracao_mm_s": 8.0, "temperatura_c": 100.0, "corrente_relativa": 1.3,
                     "vibracao_tendencia": 0.4, "temperatura_tendencia": 2.0}] * 20
        drift = self.modelo.drift(recentes)
        self.assertEqual(drift["status"], "drift")
        self.assertGreater(drift["psi_max"], 0.25)

    def test_drift_estavel_e_dados_insuficientes(self):
        # Amostras variando em torno do baseline, como a telemetria normal.
        desvios = [-1.4, -0.7, -0.3, 0.2, 0.6, 1.3]
        normais = [{"vibracao_mm_s": 2.2 + desvios[i % 6] * 0.5,
                    "temperatura_c": 62.0 + desvios[(i + 2) % 6] * 5.0,
                    "corrente_relativa": 0.82 + desvios[(i + 4) % 6] * 0.07,
                    "vibracao_tendencia": desvios[(i + 1) % 6] * 0.05,
                    "temperatura_tendencia": desvios[(i + 3) % 6] * 0.2}
                   for i in range(60)]
        self.assertIn(self.modelo.drift(normais)["status"], ("estavel", "atencao"))
        self.assertEqual(self.modelo.drift(normais[:2])["status"], "dados-insuficientes")


if __name__ == "__main__":
    unittest.main()
