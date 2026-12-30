"""Guarda somente-leitura: o teste mais importante do projeto."""
import ast
import json
import unittest
from pathlib import Path

from nuvemlimpa.collectors import ALLOWED_CALLS, METODO_PARA_ACAO, ChamadaNaoPermitida, SafeClient

RAIZ = Path(__file__).resolve().parents[1]
VERBOS_MUTANTES = ("delete_", "terminate_", "stop_", "start_", "modify_", "put_",
                   "create_", "attach_", "detach_", "authorize_", "revoke_",
                   "release_", "allocate_", "update_", "set_", "remove_",
                   "enable_", "disable_", "reboot_", "run_", "copy_", "restore_",
                   "grant_", "associate_", "disassociate_", "cancel_",
                   "register_", "deregister_", "import_", "accept_", "reject_")


class TestSomenteLeitura(unittest.TestCase):
    def test_ast_sem_verbo_mutante(self):
        ofensas = []
        for arquivo in (RAIZ / "src").rglob("*.py"):
            arvore = ast.parse(arquivo.read_text(encoding="utf-8"))
            for no in ast.walk(arvore):
                if isinstance(no, ast.Call) and isinstance(no.func, ast.Attribute):
                    nome = no.func.attr
                    if nome.startswith(VERBOS_MUTANTES):
                        ofensas.append(f"{arquivo.name}:{no.lineno} {nome}")
                # getattr(cliente, "terminate_...") também é chamada mutante
                if (isinstance(no, ast.Call) and isinstance(no.func, ast.Name)
                        and no.func.id == "getattr" and len(no.args) >= 2
                        and isinstance(no.args[1], ast.Constant)
                        and isinstance(no.args[1].value, str)
                        and no.args[1].value.startswith(VERBOS_MUTANTES)):
                    ofensas.append(f"{arquivo.name}:{no.lineno} getattr({no.args[1].value})")
        self.assertEqual(ofensas, [])

    def test_allowlist_so_leitura(self):
        for servico, metodos in ALLOWED_CALLS.items():
            for metodo in metodos:
                self.assertTrue(
                    metodo.startswith(("describe_", "list_", "get_")),
                    f"{servico}.{metodo} não parece somente leitura")

    def test_wrapper_recusa_fora_da_allowlist(self):
        class ClienteFalso:
            def describe_instances(self):
                return {}

            def terminate_instances(self):  # nunca deve ser alcançável
                raise AssertionError("chamou método mutante")

        seguro = SafeClient(ClienteFalso(), "ec2")
        self.assertEqual(seguro.describe_instances(), {})
        with self.assertRaises(ChamadaNaoPermitida):
            seguro.terminate_instances()
        # nem o cliente cru é alcançável por fora do wrapper
        with self.assertRaises(ChamadaNaoPermitida):
            seguro._cliente  # noqa: B018
        with self.assertRaises(ChamadaNaoPermitida):
            getattr(seguro, "terminate_instances")  # noqa: B009

    def test_politica_iam_confere_com_codigo(self):
        politica = json.loads((RAIZ / "docs" / "iam-policy.json").read_text(encoding="utf-8"))
        acoes = set(politica["Statement"][0]["Action"])
        esperadas = set(METODO_PARA_ACAO.values())
        self.assertEqual(acoes, esperadas)
        for acao in acoes:
            verbo = acao.split(":", 1)[1]
            self.assertTrue(verbo.startswith(("Describe", "List", "Get")), acao)
            self.assertNotIn("*", acao)


if __name__ == "__main__":
    unittest.main()
