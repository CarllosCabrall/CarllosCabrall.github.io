import unittest

from nuvemlimpa.config import Config
from tests.helpers import TAGS, ec2, ids, rds, rodar


class TestGovernanca(unittest.TestCase):
    def test_sem_tags(self):
        r = rodar({"ec2_instances": [ec2(tags={"Owner": "equipe"})]})
        achado = [a for a in r.achados if a.check_id == "GOV-SEM-TAGS"][0]
        self.assertEqual(achado.evidencia["tags_faltando"], ["Environment", "CostCenter"])
        self.assertNotIn("GOV-SEM-TAGS", ids(rodar({"ec2_instances": [ec2()]})))
        # tags obrigatórias configuráveis / desligáveis
        cfg = Config(tags_obrigatorias=[])
        self.assertNotIn("GOV-SEM-TAGS",
                         ids(rodar({"ec2_instances": [ec2(tags={})]}, cfg)))

    def test_rds_protecao_e_multiaz(self):
        r = rodar({"rds_instances": [rds(protecao_exclusao=False, multi_az=False)]})
        self.assertIn("GOV-SEM-PROTECAO-EXCLUSAO", ids(r))
        self.assertIn("GOV-RDS-SEM-MULTIAZ", ids(r))
        r = rodar({"rds_instances": [rds()]})
        self.assertNotIn("GOV-SEM-PROTECAO-EXCLUSAO", ids(r))
        self.assertNotIn("GOV-RDS-SEM-MULTIAZ", ids(r))

    def test_regiao_inesperada_so_com_config(self):
        recurso = {"ec2_instances": [ec2(regiao="eu-west-1")]}
        self.assertNotIn("GOV-REGIAO-INESPERADA", ids(rodar(recurso)))
        cfg = Config(regioes_esperadas=["sa-east-1"])
        self.assertIn("GOV-REGIAO-INESPERADA", ids(rodar(recurso, cfg)))
        self.assertNotIn("GOV-REGIAO-INESPERADA",
                         ids(rodar({"ec2_instances": [ec2()]}, cfg)))

    def test_catalogo_tem_26_checks_com_metadados(self):
        from nuvemlimpa.rules import CHECKS

        self.assertEqual(len(CHECKS), 26)
        for meta in CHECKS.values():
            for campo in ("titulo", "categoria", "descricao", "falso_positivo", "recomendacao"):
                self.assertTrue(meta[campo], (meta["id"], campo))
        self.assertEqual(dict(TAGS)["Owner"], "equipe")


if __name__ == "__main__":
    unittest.main()
