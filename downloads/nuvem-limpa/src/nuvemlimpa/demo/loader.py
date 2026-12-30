"""Demo offline: dataset fictício -> mesmo Snapshot dos coletores -> mesmas regras.

Zero credencial, zero rede, zero boto3.
"""
from __future__ import annotations

import json
from pathlib import Path

from ..config import Config
from ..models import Snapshot


def carregar_demo() -> tuple[Snapshot, Config]:
    dados = json.loads(Path(__file__).with_name("dataset.json").read_text(encoding="utf-8"))
    snap = Snapshot(
        recursos=dados["recursos"], regioes=dados["regioes"], erros=[],
        modo="demo", referencia=dados["referencia"])
    cfg = Config(regioes_esperadas=dados.get("regioes_esperadas", []))
    return snap, cfg
