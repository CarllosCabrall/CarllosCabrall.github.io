import unittest

from tests.helpers import bucket, ec2, ids, rds, rodar, snapshot_ebs, volume


class TestCusto(unittest.TestCase):
    def test_ec2_parada_dispara_e_recente_nao(self):
        r = rodar({"ec2_instances": [ec2(estado="stopped",
                                         parada_desde="2026-12-01T00:00:00+00:00")]})
        self.assertIn("CUSTO-EC2-PARADA", ids(r))
        r = rodar({"ec2_instances": [ec2(estado="stopped",
                                         parada_desde="2026-12-28T00:00:00+00:00")]})
        self.assertNotIn("CUSTO-EC2-PARADA", ids(r))
        r = rodar({"ec2_instances": [ec2(estado="running")]})
        self.assertNotIn("CUSTO-EC2-PARADA", ids(r))

    def test_ebs_solto_e_gp2(self):
        r = rodar({"ebs_volumes": [volume(estado="available")]})
        self.assertIn("CUSTO-EBS-SOLTO", ids(r))
        self.assertNotIn("CUSTO-EBS-GP2", ids(r))
        r = rodar({"ebs_volumes": [volume(tipo="gp2")]})
        self.assertIn("CUSTO-EBS-GP2", ids(r))
        self.assertNotIn("CUSTO-EBS-SOLTO", ids(r))

    def test_eip_livre(self):
        eip = {"id": "eip-1", "nome": "1.2.3.4", "regiao": "sa-east-1", "servico": "EC2",
               "ip": "1.2.3.4", "associado": False, "tags": {}}
        self.assertIn("CUSTO-EIP-LIVRE", ids(rodar({"eips": [eip]})))
        eip["associado"] = True
        self.assertNotIn("CUSTO-EIP-LIVRE", ids(rodar({"eips": [eip]})))

    def test_snapshot_antigo_fronteira_90_dias(self):
        vols = {"ebs_volumes": [volume()]}
        antigo = snapshot_ebs(criado_em="2026-10-01T12:00:00+00:00")  # 90 dias
        r = rodar({**vols, "snapshots": [antigo]})
        self.assertIn("CUSTO-SNAPSHOT-ANTIGO", ids(r))
        recente = snapshot_ebs(criado_em="2026-10-02T12:00:00+00:00")  # 89 dias
        r = rodar({**vols, "snapshots": [recente]})
        self.assertNotIn("CUSTO-SNAPSHOT-ANTIGO", ids(r))

    def test_snapshot_orfao_um_achado_so(self):
        orfao_antigo = snapshot_ebs(volume_id="vol-sumiu",
                                    criado_em="2025-01-01T00:00:00+00:00")
        r = rodar({"ebs_volumes": [volume()], "snapshots": [orfao_antigo]})
        self.assertEqual(ids(r).count("CUSTO-SNAPSHOT-ORFAO"), 1)
        self.assertNotIn("CUSTO-SNAPSHOT-ANTIGO", ids(r))

    def test_rds_parado_e_snapshot_manual_antigo(self):
        self.assertIn("CUSTO-RDS-PARADO", ids(rodar({"rds_instances": [rds(estado="stopped")]})))
        self.assertNotIn("CUSTO-RDS-PARADO", ids(rodar({"rds_instances": [rds()]})))
        snap_rds = {"id": "rs-1", "nome": "rs-1", "regiao": "sa-east-1", "servico": "RDS",
                    "tipo": "manual", "instancia_id": "db-1", "tamanho_gb": 50,
                    "criado_em": "2026-01-01T00:00:00+00:00", "tags": {}}
        self.assertIn("CUSTO-RDS-PARADO", ids(rodar({"rds_snapshots": [snap_rds]})))
        snap_rds["tipo"] = "automated"
        self.assertNotIn("CUSTO-RDS-PARADO", ids(rodar({"rds_snapshots": [snap_rds]})))

    def test_s3_sem_lifecycle_qualitativo(self):
        r = rodar({"s3_buckets": [bucket(lifecycle=False)]})
        achado = [a for a in r.achados if a.check_id == "CUSTO-S3-SEM-LIFECYCLE"][0]
        self.assertIsNone(achado.economia_mensal_usd)  # sem número inventado
        self.assertEqual(achado.economia_confianca, "qualitativa")
        self.assertNotIn("CUSTO-S3-SEM-LIFECYCLE",
                         ids(rodar({"s3_buckets": [bucket(lifecycle=True)]})))
        # sem tamanho medido (scan real): achado informativo, sem número
        r = rodar({"s3_buckets": [bucket(lifecycle=False, tamanho_gb=None)]})
        achado = [a for a in r.achados if a.check_id == "CUSTO-S3-SEM-LIFECYCLE"][0]
        self.assertEqual(achado.severidade, "informativa")
        self.assertIsNone(achado.economia_mensal_usd)
        # lifecycle desconhecido (coleta falhou): não chuta
        self.assertNotIn("CUSTO-S3-SEM-LIFECYCLE",
                         ids(rodar({"s3_buckets": [bucket(lifecycle=None)]})))


if __name__ == "__main__":
    unittest.main()
