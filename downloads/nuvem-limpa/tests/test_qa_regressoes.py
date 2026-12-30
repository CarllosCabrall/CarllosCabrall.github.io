"""Regressões do QA independente (Agente 3): defeitos achados testando
fronteiras, dados malformados, dupla contagem e falha parcial — cada
um virou teste para não voltar."""
import json
import tempfile
import unittest
from pathlib import Path

from nuvemlimpa.cli import main
from nuvemlimpa.collectors.aws import coletar_ec2, coletar_iam, coletar_rds, coletar_s3
from nuvemlimpa.config import Config, carregar_config
from nuvemlimpa.models import Snapshot
from nuvemlimpa.pipeline import executar
from nuvemlimpa.report import relatorio_html, relatorio_json, relatorio_markdown
from tests.helpers import ec2, ids, rds, regra, rodar, sg, snap, snapshot_ebs, usuario, volume


class ErroAWS(Exception):
    def __init__(self, codigo="AccessDenied"):
        self.response = {"Error": {"Code": codigo}}


class TestFronteirasEvidencia(unittest.TestCase):
    def test_sg_ipv6_evidencia_real(self):
        r = rodar({"security_groups": [sg([{"protocolo": "-1", "de": None, "ate": None,
                                            "origens": ["::/0"]}])]})
        self.assertEqual(r.achados[0].evidencia["origem"], "::/0")
        r = rodar({"security_groups": [sg([regra(443, origem="::/0")])]})
        self.assertEqual(r.achados[0].evidencia["origem"], "::/0")

    def test_sg_udp_icmp_nao_e_porta_tcp(self):
        for protocolo in ("udp", "icmp"):
            r = rodar({"security_groups": [sg([regra(22, protocolo=protocolo)])]})
            self.assertNotIn("SEG-SG-PORTA-SENSIVEL", ids(r), protocolo)

    def test_imdsv1_web_aberta_nao_combina(self):
        inst = ec2(imdsv2_obrigatorio=False, security_groups=["sg-1"])
        r = rodar({"ec2_instances": [inst], "security_groups": [sg([regra(443)])]})
        achado = [a for a in r.achados if a.check_id == "SEG-EC2-IMDSV1"][0]
        self.assertFalse(any(b["fator"] == "combinacao" for b in achado.score_breakdown))

    def test_iam_duas_chaves_fingerprints_distintos(self):
        u = usuario(chaves=[
            {"id": "AKIAAAAA1111", "estado": "Active",
             "criada_em": "2025-01-01T00:00:00+00:00", "ultimo_uso": None},
            {"id": "AKIABBBB2222", "estado": "Active",
             "criada_em": "2025-06-01T00:00:00+00:00", "ultimo_uso": None}])
        fps = [a.fingerprint for a in rodar({"iam_users": [u]}).achados]
        self.assertEqual(len(set(fps)), 2)
        # a chave inteira não aparece no relatório
        self.assertNotIn("AKIAAAAA1111", relatorio_json(rodar({"iam_users": [u]})))

    def test_iam_chave_velha_em_uso_dispara(self):
        u = usuario(chaves=[{"id": "AKIAX", "estado": "Active",
                             "criada_em": "2026-09-21T12:00:00+00:00",
                             "ultimo_uso": "2026-12-29T12:00:00+00:00"}])
        self.assertIn("SEG-IAM-CHAVE-ANTIGA", ids(rodar({"iam_users": [u]})))


class TestDuplaContagemRecomendacoes(unittest.TestCase):
    def test_soma_recomendacoes_bate_com_total(self):
        r = rodar({"ebs_volumes": [volume(estado="available", tipo="gp2", tamanho_gb=100)]})
        soma = round(sum(x["economia_mensal_usd"] for x in r.recomendacoes), 2)
        self.assertEqual(soma, r.resumo["economia_mensal_usd"])


class TestDadosMalformados(unittest.TestCase):
    def test_recursos_quebrados_nao_derrubam_scan(self):
        r = rodar({
            "ebs_volumes": [None, {"estado": "available", "tipo": "gp2",
                                   "tamanho_gb": "50", "regiao": "sa-east-1"},
                            volume(estado="available", tamanho_gb=-50),
                            volume(tags=["Owner"])],
            "rds_instances": [rds(backup_retencao_dias=None)],
            "security_groups": [{"regras_entrada": [regra(22)], "regiao": "sa-east-1"}],
        })
        self.assertGreaterEqual(r.resumo["economia_mensal_usd"], 0)

    def test_snapshot_orfao_com_coleta_de_volumes_falha(self):
        s = snap({"snapshots": [snapshot_ebs(criado_em="2026-12-20T00:00:00+00:00")]},
                 erros=[{"servico": "EC2 volumes", "regiao": "sa-east-1", "erro": "x"}])
        self.assertNotIn("CUSTO-SNAPSHOT-ORFAO", ids(executar(s, Config())))

    def test_config_invalida_erro_claro(self):
        for conteudo in ('[economia]\ncambio_usd_brl=-5.0\n',
                         '[governanca]\ntags_obrigatorias="Owner"\n',
                         '[limiares]\nportas_sensiveis="22"\n',
                         '[supressoes]\nfingerprint="x"\n',
                         '[limiares]\nsnapshot_antigo_dias="90"\n'):
            with tempfile.NamedTemporaryFile("w", suffix=".toml", delete=False) as f:
                f.write(conteudo)
                caminho = f.name
            with self.assertRaises(ValueError, msg=conteudo):
                carregar_config(caminho)


class TestSupressaoBaselineRelatorios(unittest.TestCase):
    def _resultado_suprimido(self):
        recursos = {"ebs_volumes": [volume(estado="available")]}
        fp = rodar(recursos).achados[0].fingerprint
        cfg = Config(supressoes=[{"fingerprint": fp, "motivo": "guardado p/ migração",
                                  "expira_em": "2027-01-31"}])
        return recursos, cfg, rodar(recursos, cfg)

    def test_suprimido_aparece_no_html_e_markdown(self):
        _, _, r = self._resultado_suprimido()
        self.assertIn("guardado p/ migração", relatorio_html(r))
        self.assertIn("guardado p/ migração", relatorio_markdown(r))

    def test_suprimido_nao_e_resolvido_no_baseline(self):
        recursos, cfg, _ = self._resultado_suprimido()
        baseline = json.loads(relatorio_json(rodar(recursos)))
        r = executar(snap(recursos), cfg, baseline=baseline)
        self.assertEqual(r.resolvidos, [])

    def test_markdown_escapa_nome_malicioso(self):
        r = rodar({"ebs_volumes": [volume(
            estado="available", nome='"><img src=x onerror=alert(1)>\n# titulo')]})
        md = relatorio_markdown(r)
        self.assertNotIn("<img", md)
        self.assertNotIn("\n# titulo", md)


class TestColetoresParcialEPaginacao(unittest.TestCase):
    def test_s3_access_denied_vira_parcial_sem_falso_positivo(self):
        class S3Negado:
            def list_buckets(self):
                return {"Buckets": [{"Name": "bucket-x"}]}

            def get_bucket_location(self, Bucket):
                return {"LocationConstraint": "sa-east-1"}

            def __getattr__(self, nome):
                def negado(**kwargs):
                    raise ErroAWS()
                return negado

        snap_ = Snapshot()
        coletar_s3(S3Negado(), snap_)
        self.assertTrue(snap_.parcial)
        achados = ids(executar(snap_, Config()))
        self.assertNotIn("SEG-S3-SEM-CRIPTO", achados)
        self.assertNotIn("SEG-S3-PUBLICO", achados)
        self.assertNotIn("CUSTO-S3-SEM-LIFECYCLE", achados)

    def test_iam_mfa_negado_nao_vira_sem_mfa(self):
        class IamNegado:
            def list_users(self):
                return {"Users": [{"UserName": "ana"}]}

            def get_login_profile(self, UserName):
                return {"LoginProfile": {}}

            def list_mfa_devices(self, UserName):
                raise ErroAWS()

            def list_access_keys(self, UserName):
                return {"AccessKeyMetadata": []}

        snap_ = Snapshot()
        coletar_iam(IamNegado(), snap_)
        self.assertTrue(snap_.parcial)
        self.assertNotIn("SEG-IAM-SEM-MFA", ids(executar(snap_, Config())))

    def test_paginacao_rds_iam_ec2(self):
        class RdsPaginado:
            def describe_db_instances(self, Marker=None):
                if Marker is None:
                    return {"DBInstances": [{"DBInstanceIdentifier": "db-1"}],
                            "Marker": "p2"}
                return {"DBInstances": [{"DBInstanceIdentifier": "db-2"}]}

            def describe_db_snapshots(self, SnapshotType, Marker=None):
                return {"DBSnapshots": []}

        class IamPaginado:
            def list_users(self, Marker=None):
                if Marker is None:
                    return {"Users": [{"UserName": "ana"}], "Marker": "p2"}
                return {"Users": [{"UserName": "bruno"}]}

            def get_login_profile(self, UserName):
                raise ErroAWS("NoSuchEntity")

            def list_mfa_devices(self, UserName):
                return {"MFADevices": [{}]}

            def list_access_keys(self, UserName):
                return {"AccessKeyMetadata": []}

        class Ec2Paginado:
            def describe_instances(self, NextToken=None):
                return {"Reservations": []}

            def describe_volumes(self, NextToken=None):
                if NextToken is None:
                    return {"Volumes": [{"VolumeId": "vol-1", "State": "in-use",
                                         "VolumeType": "gp3", "Size": 10,
                                         "Encrypted": True, "Tags": []}],
                            "NextToken": "p2"}
                return {"Volumes": [{"VolumeId": "vol-2", "State": "in-use",
                                     "VolumeType": "gp3", "Size": 10,
                                     "Encrypted": True, "Tags": []}]}

            def describe_snapshots(self, OwnerIds, NextToken=None):
                return {"Snapshots": []}

            def describe_addresses(self):
                return {"Addresses": []}

            def describe_security_groups(self, NextToken=None):
                return {"SecurityGroups": []}

        snap_ = Snapshot()
        coletar_rds(RdsPaginado(), "sa-east-1", snap_)
        coletar_iam(IamPaginado(), snap_)
        coletar_ec2(Ec2Paginado(), "sa-east-1", snap_)
        self.assertEqual(len(snap_.lista("rds_instances")), 2)
        self.assertEqual(len(snap_.lista("iam_users")), 2)
        self.assertEqual(len(snap_.lista("ebs_volumes")), 2)

    def test_ec2_parada_desde_state_transition(self):
        class Ec2Parada:
            def describe_instances(self, NextToken=None):
                return {"Reservations": [{"Instances": [{
                    "InstanceId": "i-1", "InstanceType": "t3.micro",
                    "State": {"Name": "stopped"}, "LaunchTime": None,
                    "StateTransitionReason": "User initiated (2026-12-01 10:00:00 GMT)",
                    "BlockDeviceMappings": [], "SecurityGroups": [],
                    "MetadataOptions": {"HttpTokens": "required"}, "Tags": []}]}]}

            def describe_volumes(self, NextToken=None):
                return {"Volumes": []}

            def describe_snapshots(self, OwnerIds, NextToken=None):
                return {"Snapshots": []}

            def describe_addresses(self):
                return {"Addresses": []}

            def describe_security_groups(self, NextToken=None):
                return {"SecurityGroups": []}

        snap_ = Snapshot()
        coletar_ec2(Ec2Parada(), "sa-east-1", snap_)
        self.assertTrue(snap_.lista("ec2_instances")[0]["parada_desde"]
                        .startswith("2026-12-01"))


class TestCliExitCodes(unittest.TestCase):
    def test_format_vazio_exit_2(self):
        with tempfile.TemporaryDirectory() as tmp:
            self.assertEqual(main(["demo", "--output", tmp, "--format", ""]), 2)
            self.assertEqual(main(["demo", "--output", tmp, "--format", ",,"]), 2)

    def test_config_lixo_exit_2(self):
        with tempfile.TemporaryDirectory() as tmp:
            cfg = Path(tmp) / "ruim.toml"
            cfg.write_text("isso nao e toml [[[", encoding="utf-8")
            self.assertEqual(main(["demo", "--output", tmp, "--config", str(cfg)]), 2)

    def test_baseline_lixo_exit_2(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp) / "base.json"
            base.write_text('{"achados": [{"sem_fingerprint": 1}]}', encoding="utf-8")
            self.assertEqual(main(["demo", "--output", tmp, "--baseline", str(base)]), 2)


if __name__ == "__main__":
    unittest.main()


class TestFalhaTotal(unittest.TestCase):
    def test_scan_sem_nenhuma_coleta_nao_e_nota_100(self):
        from unittest import mock

        import nuvemlimpa.collectors.aws as aws_mod

        snap_ = Snapshot(modo="real", regioes=["sa-east-1"],
                         erros=[{"servico": "EC2", "regiao": "sa-east-1",
                                 "erro": "NoCredentialsError: x"}],
                         coletas_ok=0)
        r = executar(snap_, Config())
        self.assertTrue(r.resumo["sem_verificacao"])
        self.assertNotEqual(r.resumo["nota_saude"], 100)
        with tempfile.TemporaryDirectory() as tmp:
            with mock.patch.object(aws_mod, "coletar_aws", return_value=snap_):
                self.assertEqual(main(["scan", "--output", tmp, "--format", "json"]), 2)
