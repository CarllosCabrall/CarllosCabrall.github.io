"""ETL bronze → prata → ouro: validação, dedup, qualidade e agregação."""
import unittest
from datetime import datetime, timedelta, timezone

from app.etl import IngestaoETL, montar_features
from app.repositorio import Repositorio

AGORA = datetime(2027, 1, 1, 12, 0, tzinfo=timezone.utc)


def payload(seq=1, ts=AGORA, **extra):
    base = {"ativoId": "MOT-001", "ts": ts.isoformat(), "seq": seq, "ligado": True,
            "vibracaoMmS": 2.2, "temperaturaC": 62.0, "correnteA": 78.0,
            "rotacaoRpm": 1780, "horimetroH": 1000.0}
    base.update(extra)
    return base


class TestETL(unittest.TestCase):
    def setUp(self):
        self.repo = Repositorio(":memory:")
        self.repo.semear_motores()
        self.etl = IngestaoETL(self.repo)

    def tearDown(self):
        self.repo.fechar()

    def test_aceita_e_grava_bronze_e_prata(self):
        resultado = self.etl.ingerir(payload(), recebido_em=AGORA)
        self.assertEqual(resultado["status"], "aceita")
        self.assertEqual(resultado["qualidade"], "ok")
        contagens = self.repo.contagens()
        self.assertEqual((contagens["bronze_leituras"], contagens["prata_leituras"]), (1, 1))

    def test_duplicada_nao_duplica_prata_mas_fica_no_bronze(self):
        self.etl.ingerir(payload(), recebido_em=AGORA)
        repetida = self.etl.ingerir(payload(), recebido_em=AGORA)
        self.assertEqual(repetida["status"], "duplicada")
        contagens = self.repo.contagens()
        self.assertEqual((contagens["bronze_leituras"], contagens["prata_leituras"]), (2, 1))

    def test_fora_de_faixa_marcada_e_fora_da_agregacao_valida(self):
        resultado = self.etl.ingerir(payload(vibracaoMmS=999.0), recebido_em=AGORA)
        self.assertEqual(resultado["qualidade"], "fora-de-faixa")
        self.assertEqual(self.repo.listar_prata("MOT-001", apenas_validas=True), [])

    def test_atrasada_aceita_e_marcada_futura_rejeitada(self):
        atrasada = self.etl.ingerir(payload(ts=AGORA - timedelta(minutes=30)),
                                    recebido_em=AGORA)
        self.assertEqual((atrasada["status"], atrasada["qualidade"]), ("aceita", "atrasada"))
        futura = self.etl.ingerir(payload(seq=2, ts=AGORA + timedelta(hours=2)),
                                  recebido_em=AGORA)
        self.assertEqual((futura["status"], futura["qualidade"]), ("rejeitada", "futura"))

    def test_ativo_desconhecido_e_campo_ausente(self):
        desconhecido = self.etl.ingerir(payload(ativoId="MOT-999"), recebido_em=AGORA)
        self.assertEqual(desconhecido["qualidade"], "ativo-desconhecido")
        incompleto = payload()
        del incompleto["temperaturaC"]
        self.assertEqual(self.etl.ingerir(incompleto, recebido_em=AGORA)["qualidade"], "invalida")

    def test_ouro_agrega_janela_e_e_idempotente(self):
        for seq in range(1, 7):
            self.etl.ingerir(payload(seq=seq, ts=AGORA + timedelta(seconds=seq * 5),
                                     vibracaoMmS=2.0 + seq * 0.1),
                             recebido_em=AGORA + timedelta(minutes=1))
        janela = self.etl.agregar_janela("MOT-001", AGORA, 60)
        self.assertEqual(janela["qtd_validas"], 6)
        self.assertAlmostEqual(janela["vibracao_media"], 2.35, places=2)
        de_novo = self.etl.agregar_janela("MOT-001", AGORA, 60)
        self.assertEqual(janela, de_novo)
        self.assertEqual(len(self.repo.listar_ouro("MOT-001")), 1)

    def test_features_com_tendencia_e_corrente_relativa(self):
        for seq in range(1, 7):
            self.etl.ingerir(payload(seq=seq, ts=AGORA + timedelta(seconds=seq * 5),
                                     vibracaoMmS=2.0 + seq * 0.5, correnteA=96.0),
                             recebido_em=AGORA + timedelta(minutes=1))
        motor = self.repo.obter_motor("MOT-001")
        features = montar_features(self.repo.listar_prata("MOT-001", apenas_validas=True), motor)
        self.assertAlmostEqual(features["vibracao_tendencia"], 0.5, places=3)
        self.assertAlmostEqual(features["corrente_relativa"], 1.0, places=3)


if __name__ == "__main__":
    unittest.main()
