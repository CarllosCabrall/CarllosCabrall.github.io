import unittest

from nuvemlimpa.config import Config
from nuvemlimpa.models import Finding
from nuvemlimpa.pricing import Pricing, total_sem_dupla_contagem
from nuvemlimpa.scoring import nota_saude, pontuar, severidade_de_pontos
from tests.helpers import ec2, ids, rodar, volume


class TestPricing(unittest.TestCase):
    def test_catalogo_valido(self):
        p = Pricing()
        for regiao, dados in p.catalogo["regioes"].items():
            for preco in dados["ebs_gb_mes"].values():
                self.assertGreater(preco, 0, regiao)
        self.assertTrue(p.catalogo["fontes"])
        self.assertTrue(p.versao)

    def test_formulas(self):
        p = Pricing()
        valor, formula, prem = p.ebs("gp3", 100, "us-east-1")
        self.assertEqual(valor, 8.0)
        self.assertIn("100 GB", formula)
        valor, _, _ = p.ebs_gp2_para_gp3(100, "us-east-1")
        self.assertEqual(valor, 2.0)
        valor, _, _ = p.eip_ocioso("us-east-1")
        self.assertEqual(valor, 3.65)

    def test_regiao_fora_do_catalogo_declara_fallback(self):
        _, _, prem = Pricing().ebs("gp3", 10, "eu-west-1")
        self.assertEqual(prem["regiao_preco"], "us-east-1")
        self.assertIn("aviso", prem)

    def test_snapshot_e_teto_declarado(self):
        _, formula, prem = Pricing().snapshot_ebs(100, "sa-east-1")
        self.assertIn("até", formula)
        self.assertTrue(prem["teto"])

    def test_anti_dupla_contagem_volume_solto_gp2(self):
        r = rodar({"ebs_volumes": [volume(estado="available", tipo="gp2", tamanho_gb=100)]})
        self.assertIn("CUSTO-EBS-SOLTO", ids(r))
        self.assertIn("CUSTO-EBS-GP2", ids(r))
        cheio = Pricing().ebs("gp2", 100, "sa-east-1")[0]
        # total = valor cheio (remover), não cheio + diferença gp2->gp3
        self.assertEqual(total_sem_dupla_contagem(r.achados), cheio)
        self.assertEqual(r.resumo["economia_mensal_usd"], cheio)

    def test_ec2_parada_nao_conta_disco_duas_vezes(self):
        r = rodar({"ec2_instances": [ec2(estado="stopped", volumes=["vol-1"],
                                         parada_desde="2026-01-01T00:00:00+00:00")],
                   "ebs_volumes": [volume(estado="available", tamanho_gb=100)]})
        parada = [a for a in r.achados if a.check_id == "CUSTO-EC2-PARADA"][0]
        self.assertIsNone(parada.economia_mensal_usd)
        self.assertGreater(parada.evidencia["custo_residual_discos_usd_mes"], 0)

    def test_cambio_opcional(self):
        recursos = {"ebs_volumes": [volume(estado="available")]}
        sem = rodar(recursos)
        self.assertNotIn("economia_mensal_brl", sem.resumo)
        com = rodar(recursos, Config(cambio_usd_brl=5.0, cambio_data="2026-12-30"))
        self.assertAlmostEqual(com.resumo["economia_mensal_brl"],
                               com.resumo["economia_mensal_usd"] * 5.0, places=2)


def _finding(pontos_base, categoria="seguranca", check="X"):
    return Finding(check_id=check, titulo="t", categoria=categoria, recurso_tipo="r",
                   recurso_id="r-1", recurso_nome="r-1", regiao="sa-east-1",
                   evidencia={}, recomendacao="r", pontos_base=pontos_base)


class TestScoring(unittest.TestCase):
    def test_faixas(self):
        self.assertEqual(severidade_de_pontos(80), "critica")
        self.assertEqual(severidade_de_pontos(79), "alta")
        self.assertEqual(severidade_de_pontos(60), "alta")
        self.assertEqual(severidade_de_pontos(40), "media")
        self.assertEqual(severidade_de_pontos(20), "baixa")
        self.assertEqual(severidade_de_pontos(19), "informativa")

    def test_breakdown_explica_e_respeita_teto(self):
        a = _finding(90)
        a.fatores = [{"fator": "exposicao", "pontos": 30, "motivo": "internet"}]
        pontuar(a)
        self.assertEqual(a.pontos, 100)
        self.assertEqual(len(a.score_breakdown), 2)

    def test_nota_limpa_e_parcial_sem_a(self):
        nota, conceito, _ = nota_saude([], parcial=False)
        self.assertEqual((nota, conceito), (100, "A"))
        nota, conceito, _ = nota_saude([], parcial=True)
        self.assertNotEqual(conceito, "A")

    def test_nota_decaimento_mesmo_check(self):
        um = [pontuar(_finding(85, check="C1"))]
        dez = [pontuar(_finding(85, check="C1")) for _ in range(10)]
        nota_um, _, _ = nota_saude(um, parcial=False)
        nota_dez, _, _ = nota_saude(dez, parcial=False)
        self.assertGreater(nota_dez, 0)  # 10 repetidos não zeram sozinhos
        self.assertLess(nota_dez, nota_um)


if __name__ == "__main__":
    unittest.main()
