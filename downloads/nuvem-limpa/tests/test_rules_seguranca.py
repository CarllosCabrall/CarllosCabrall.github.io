import unittest

from tests.helpers import bucket, ec2, ids, rds, regra, rodar, sg, snapshot_ebs, usuario, volume


class TestSeguranca(unittest.TestCase):
    def test_sg_porta_sensivel(self):
        r = rodar({"security_groups": [sg([regra(22)])]})
        achado = [a for a in r.achados if a.check_id == "SEG-SG-PORTA-SENSIVEL"][0]
        self.assertEqual(achado.severidade, "critica")
        self.assertEqual(achado.evidencia["porta"], 22)
        # origem restrita não dispara; 443 não é sensível
        r = rodar({"security_groups": [sg([regra(22, "203.0.113.10/32")])]})
        self.assertNotIn("SEG-SG-PORTA-SENSIVEL", ids(r))
        r = rodar({"security_groups": [sg([regra(443)])]})
        self.assertNotIn("SEG-SG-PORTA-SENSIVEL", ids(r))
        # faixa que cobre porta sensível dispara
        r = rodar({"security_groups": [sg([regra(20, ate=30)])]})
        self.assertIn("SEG-SG-PORTA-SENSIVEL", ids(r))
        # IPv6 aberto também
        r = rodar({"security_groups": [sg([regra(5432, "::/0")])]})
        self.assertIn("SEG-SG-PORTA-SENSIVEL", ids(r))

    def test_sg_tudo_aberto_nao_triplica(self):
        r = rodar({"security_groups": [sg([{"protocolo": "-1", "de": None, "ate": None,
                                            "origens": ["0.0.0.0/0"]}])]})
        self.assertIn("SEG-SG-TUDO-ABERTO", ids(r))
        self.assertNotIn("SEG-SG-PORTA-SENSIVEL", ids(r))
        r = rodar({"security_groups": [sg([regra(8080, "10.0.0.0/16")])]})
        self.assertNotIn("SEG-SG-TUDO-ABERTO", ids(r))

    def test_sg_http_informativa(self):
        r = rodar({"security_groups": [sg([regra(80), regra(443)])]})
        achado = [a for a in r.achados if a.check_id == "SEG-SG-HTTP-ABERTO"][0]
        self.assertEqual(achado.severidade, "informativa")

    def test_criptografia(self):
        self.assertIn("SEG-EBS-SEM-CRIPTO",
                      ids(rodar({"ebs_volumes": [volume(criptografado=False)]})))
        self.assertNotIn("SEG-EBS-SEM-CRIPTO", ids(rodar({"ebs_volumes": [volume()]})))
        self.assertIn("SEG-SNAPSHOT-SEM-CRIPTO", ids(rodar(
            {"ebs_volumes": [volume()], "snapshots": [snapshot_ebs(criptografado=False)]})))
        self.assertIn("SEG-RDS-SEM-CRIPTO",
                      ids(rodar({"rds_instances": [rds(criptografado=False)]})))
        self.assertNotIn("SEG-RDS-SEM-CRIPTO", ids(rodar({"rds_instances": [rds()]})))
        self.assertIn("SEG-S3-SEM-CRIPTO",
                      ids(rodar({"s3_buckets": [bucket(criptografia_padrao=None)]})))
        self.assertNotIn("SEG-S3-SEM-CRIPTO", ids(rodar({"s3_buckets": [bucket()]})))

    def test_s3_versionamento(self):
        self.assertIn("SEG-S3-SEM-VERSIONAMENTO",
                      ids(rodar({"s3_buckets": [bucket(versionamento=None)]})))
        self.assertNotIn("SEG-S3-SEM-VERSIONAMENTO", ids(rodar({"s3_buckets": [bucket()]})))

    def test_rds_publico_e_backup(self):
        r = rodar({"rds_instances": [rds(publico=True)]})
        achado = [a for a in r.achados if a.check_id == "SEG-RDS-PUBLICO"][0]
        self.assertEqual(achado.severidade, "critica")
        self.assertNotIn("SEG-RDS-PUBLICO", ids(rodar({"rds_instances": [rds()]})))
        for retencao, dispara in [(0, True), (3, True), (7, False), (14, False)]:
            r = rodar({"rds_instances": [rds(backup_retencao_dias=retencao)]})
            self.assertEqual("SEG-RDS-SEM-BACKUP" in ids(r), dispara, retencao)

    def test_s3_publico_niveis(self):
        r = rodar({"s3_buckets": [bucket(policy_publica=True,
                                         bloqueio_publico_completo=False)]})
        achado = [a for a in r.achados if a.check_id == "SEG-S3-PUBLICO"][0]
        self.assertEqual(achado.severidade, "critica")
        r = rodar({"s3_buckets": [bucket(bloqueio_publico_completo=False)]})
        achado = [a for a in r.achados if a.check_id == "SEG-S3-PUBLICO"][0]
        self.assertEqual(achado.severidade, "alta")
        r = rodar({"s3_buckets": [bucket(policy_publica=True)]})  # bloqueio segura
        achado = [a for a in r.achados if a.check_id == "SEG-S3-PUBLICO"][0]
        self.assertLess(achado.pontos, 65)
        self.assertNotIn("SEG-S3-PUBLICO", ids(rodar({"s3_buckets": [bucket()]})))

    def test_iam_mfa_e_chave(self):
        self.assertIn("SEG-IAM-SEM-MFA", ids(rodar({"iam_users": [usuario(mfa=False)]})))
        self.assertNotIn("SEG-IAM-SEM-MFA", ids(rodar({"iam_users": [usuario()]})))
        self.assertNotIn("SEG-IAM-SEM-MFA",
                         ids(rodar({"iam_users": [usuario(mfa=False, tem_console=False)]})))
        chave_velha = {"id": "AKIA1234", "estado": "Active",
                       "criada_em": "2025-01-01T00:00:00+00:00", "ultimo_uso": None}
        r = rodar({"iam_users": [usuario(chaves=[chave_velha])]})
        self.assertIn("SEG-IAM-CHAVE-ANTIGA", ids(r))
        # evidência nunca mostra a chave inteira
        achado = [a for a in r.achados if a.check_id == "SEG-IAM-CHAVE-ANTIGA"][0]
        self.assertNotIn("AKIA1234", str(achado.evidencia))
        chave_nova = dict(chave_velha, criada_em="2026-12-01T00:00:00+00:00",
                          ultimo_uso="2026-12-29T00:00:00+00:00")
        self.assertNotIn("SEG-IAM-CHAVE-ANTIGA",
                         ids(rodar({"iam_users": [usuario(chaves=[chave_nova])]})))
        chave_inativa = dict(chave_velha, estado="Inactive")
        self.assertNotIn("SEG-IAM-CHAVE-ANTIGA",
                         ids(rodar({"iam_users": [usuario(chaves=[chave_inativa])]})))

    def test_imdsv1_e_combinacao_com_sg_aberto(self):
        r = rodar({"ec2_instances": [ec2(imdsv2_obrigatorio=False)]})
        self.assertIn("SEG-EC2-IMDSV1", ids(r))
        self.assertNotIn("SEG-EC2-IMDSV1", ids(rodar({"ec2_instances": [ec2()]})))
        r = rodar({"ec2_instances": [ec2(imdsv2_obrigatorio=False, security_groups=["sg-1"])],
                   "security_groups": [sg([regra(22)])]})
        achado = [a for a in r.achados if a.check_id == "SEG-EC2-IMDSV1"][0]
        self.assertTrue(any(b["fator"] == "combinacao" for b in achado.score_breakdown))


if __name__ == "__main__":
    unittest.main()
