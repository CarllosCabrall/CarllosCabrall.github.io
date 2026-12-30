from __future__ import annotations

import json

from ..models import ScanResult
from ..rules import CHECKS


def relatorio_json(resultado: ScanResult) -> str:
    dados = resultado.to_dict()
    dados["checks"] = [CHECKS[k] for k in sorted(CHECKS)]
    return json.dumps(dados, ensure_ascii=False, indent=2)
