import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from nuvemlimpa.cli import main
from nuvemlimpa.config import Config
from nuvemlimpa.demo import carregar_demo
from nuvemlimpa.pipeline import executar
from nuvemlimpa.report import relatorio_html, relatorio_json, relatorio_markdown
from tests.helpers import ec2, rodar, volume

RAIZ = Path(__file__).resolve().parents[1]


class TestRelatorios(unittest.TestCase):
    def test_json_schema_e_banner_demo(self):
        snap, cfg = carregar_demo()
        dados = json.loads(relatorio_json(executar(snap, cfg)))
        self.assertEqual(dados["schema_version"], "1.0")
        self.assertEqual(dados["scan"]["modo"], "demo")
        self.assertNotIn("conta_id", dados["scan"])
        for achado in dados["achados"]:
            self.assertTrue(achado["fingerprint"])
            self.assertTrue(achado["score_breakdown"])
            self.assertTrue(achado["evidencia"])
        self.assertEqual(len(dados["checks"]), 26)

    def test_html_escapa_nome_malicioso_e_sem_cdn(self):
        r = rodar({"ebs_volumes": [volume(estado="available",
                                          nome="<script>alert(1)</script>")]})
        pagina = relatorio_html(r)
        self.assertNotIn("<script>alert(1)</script>", pagina)
        self.assertIn("&lt;script&gt;", pagina)
        self.assertNotIn("http://", pagina)
        self.assertNotIn("https://cdn", pagina)

    def test_markdown_demo_avisa_ficticio(self):
        snap, cfg = carregar_demo()
        md = relatorio_markdown(executar(snap, cfg))
        self.assertIn("Dados fictícios", md)
        self.assertIn("Recomendações por impacto", md)


class TestCli(unittest.TestCase):
    def test_demo_gera_arquivos_e_exit_zero(self):
        with tempfile.TemporaryDirectory() as tmp:
            codigo = main(["demo", "--output", tmp])
            self.assertEqual(codigo, 0)
            self.assertTrue((Path(tmp) / "demo-relatorio.html").exists())
            self.assertTrue((Path(tmp) / "demo-relatorio.json").exists())
            self.assertTrue((Path(tmp) / "demo-relatorio.md").exists())

    def test_fail_on_critica_exit_1(self):
        with tempfile.TemporaryDirectory() as tmp:
            codigo = main(["demo", "--output", tmp, "--format", "json",
                           "--fail-on", "critica"])
            self.assertEqual(codigo, 1)  # demo tem críticas de propósito

    def test_formato_invalido_exit_2(self):
        with tempfile.TemporaryDirectory() as tmp:
            self.assertEqual(main(["demo", "--output", tmp, "--format", "pdf"]), 2)

    def test_checks_lista_catalogo(self):
        self.assertEqual(main(["checks"]), 0)

    def test_demo_sem_boto3_sem_credencial(self):
        """Demo roda com boto3 bloqueado e sem variáveis AWS: zero rede/credencial."""
        codigo = (
            "import sys; sys.modules['boto3'] = None; sys.modules['botocore'] = None;"
            "sys.path.insert(0, 'src');"
            "from nuvemlimpa.cli import main;"
            "raise SystemExit(main(['demo', '--output', sys.argv[1], '--format', 'json']))"
        )
        with tempfile.TemporaryDirectory() as tmp:
            env = {k: v for k, v in os.environ.items() if not k.startswith("AWS_")}
            proc = subprocess.run([sys.executable, "-c", codigo, tmp], cwd=RAIZ,
                                  env=env, capture_output=True, text=True, timeout=60)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertIn("dados fictícios", proc.stdout)


class TestBaselineSupressao(unittest.TestCase):
    def test_baseline_marca_novo_persistente_resolvido(self):
        recursos = {"ebs_volumes": [volume(estado="available")]}
        primeiro = rodar(recursos)
        baseline = json.loads(relatorio_json(primeiro))
        segundo = executar(primeiro.snapshot, Config(), baseline=baseline)
        self.assertTrue(all(a.status_diff == "persistente" for a in segundo.achados))
        vazio = rodar({"ec2_instances": [ec2()]})
        terceiro = executar(vazio.snapshot, Config(), baseline=baseline)
        self.assertTrue(terceiro.resolvidos)
        self.assertEqual(terceiro.resolvidos[0]["status_diff"], "resolvido")

    def test_supressao_exige_motivo_e_validade(self):
        recursos = {"ebs_volumes": [volume(estado="available")]}
        fp = rodar(recursos).achados[0].fingerprint
        valida = Config(supressoes=[{"fingerprint": fp, "motivo": "guardado p/ migração",
                                     "expira_em": "2027-01-31"}])
        r = rodar(recursos, valida)
        self.assertEqual(r.resumo["suprimidos"], 1)
        expirada = Config(supressoes=[{"fingerprint": fp, "motivo": "x",
                                       "expira_em": "2020-01-01"}])
        r = rodar(recursos, expirada)
        self.assertEqual(r.resumo["suprimidos"], 0)
        sem_motivo = Config(supressoes=[{"fingerprint": fp, "expira_em": "2027-01-31"}])
        r = rodar(recursos, sem_motivo)
        self.assertEqual(r.resumo["suprimidos"], 0)


class TestGoldenDemo(unittest.TestCase):
    def test_demo_bate_com_golden(self):
        golden = json.loads((RAIZ / "tests" / "golden" / "demo-scan.json")
                            .read_text(encoding="utf-8"))
        snap, cfg = carregar_demo()
        r = executar(snap, cfg)
        self.assertEqual(r.resumo["nota_saude"], golden["nota_saude"])
        self.assertEqual(r.resumo["conceito"], golden["conceito"])
        self.assertEqual(r.resumo["por_severidade"], golden["por_severidade"])
        self.assertEqual(r.resumo["economia_mensal_usd"], golden["economia_mensal_usd"])
        self.assertEqual(sorted(a.fingerprint for a in r.achados), golden["fingerprints"])
        self.assertEqual(snap.total_recursos, golden["recursos_analisados"])


if __name__ == "__main__":
    unittest.main()
