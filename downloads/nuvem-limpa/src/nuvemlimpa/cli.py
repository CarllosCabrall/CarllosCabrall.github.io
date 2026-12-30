from __future__ import annotations

import argparse
import sys
from pathlib import Path

from . import __version__
from .config import Config, carregar_config
from .models import ORDEM_SEVERIDADE
from .pipeline import carregar_baseline, executar
from .report import relatorio_html, relatorio_json, relatorio_markdown
from .rules import CHECKS


def _m(v):
    return f"{v:,.2f}".replace(",", "X").replace(".", ",").replace("X", ".")


FORMATOS = {"html": ("relatorio.html", relatorio_html),
            "json": ("relatorio.json", relatorio_json),
            "md": ("relatorio.md", relatorio_markdown)}


def _parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(
        prog="nuvemlimpa",
        description="Scanner AWS somente leitura: encontra desperdício e risco, nunca altera nada.")
    p.add_argument("--version", action="version", version=f"nuvemlimpa {__version__}")
    sub = p.add_subparsers(dest="comando", required=True)

    def comuns(sp):
        sp.add_argument("--format", default="html,json,md",
                        help="formatos separados por vírgula: html,json,md")
        sp.add_argument("--output", default="./relatorios", help="pasta de saída")
        sp.add_argument("--config", help="arquivo nuvemlimpa.toml")
        sp.add_argument("--baseline", help="JSON de scan anterior para diff")
        sp.add_argument("--fail-on", choices=["critica", "alta", "media", "baixa"],
                        help="exit 1 se houver achado nesta severidade ou acima (CI)")
        sp.add_argument("--strict", action="store_true",
                        help="exit 3 se o scan for parcial")
        sp.add_argument("--sem-cor", action="store_true", help="saída sem cores")

    demo = sub.add_parser("demo", help="offline, dados fictícios, zero credencial/rede")
    comuns(demo)

    scan = sub.add_parser("scan", help="scan somente leitura na sua conta AWS")
    comuns(scan)
    scan.add_argument("--profile", help="perfil AWS já configurado (nunca passe chave/senha)")
    scan.add_argument("--region", default="sa-east-1")
    scan.add_argument("--all-regions", action="store_true")
    scan.add_argument("--incluir-conta", action="store_true",
                      help="inclui o ID da conta no relatório (desligado por padrão)")

    checks = sub.add_parser("checks", help="lista o catálogo de checks")
    checks.add_argument("--categoria", choices=["custo", "seguranca", "governanca"])
    return p


def _cmd_checks(args) -> int:
    mostrados = 0
    for meta in sorted(CHECKS.values(), key=lambda m: (m["categoria"], m["id"])):
        if args.categoria and meta["categoria"] != args.categoria:
            continue
        mostrados += 1
        print(f"{meta['id']:<28} [{meta['categoria']}] {meta['titulo']}")
        print(f"{'':<28} {meta['descricao']}")
        print(f"{'':<28} Pode ser intencional quando: {meta['falso_positivo']}")
    rotulo = f" na categoria {args.categoria}" if args.categoria else ""
    print(f"\nTotal: {mostrados} checks{rotulo} (catálogo completo: {len(CHECKS)}). "
          "Todos somente leitura.")
    return 0


def _rodar(args, snapshot, cfg: Config) -> int:
    baseline = carregar_baseline(args.baseline) if getattr(args, "baseline", None) else None
    resultado = executar(snapshot, cfg, baseline=baseline)
    formatos = list(dict.fromkeys(f.strip() for f in args.format.split(",") if f.strip()))
    invalidos = [f for f in formatos if f not in FORMATOS]
    if invalidos or not formatos:
        print(f"Formato inválido: {', '.join(invalidos) or '(vazio)'} (use html,json,md)",
              file=sys.stderr)
        return 2
    destino = Path(args.output)
    destino.mkdir(parents=True, exist_ok=True)
    prefixo = "demo-" if snapshot.modo == "demo" else ""
    caminhos = []
    for fmt in formatos:
        nome, gerador = FORMATOS[fmt]
        caminho = destino / f"{prefixo}{nome}"
        caminho.write_text(gerador(resultado), encoding="utf-8")
        caminhos.append(str(caminho))
    s = resultado.resumo
    if snapshot.modo == "demo":
        print("🧪 Demonstração com dados fictícios — nenhum dado real, zero credencial/rede.")
    print(f"☁️  NuvemLimpa: nota {s['nota_saude']}/100 ({s['conceito']})"
          f"{' [parcial]' if s['nota_parcial'] else ''} · "
          f"{s['total_achados']} achados "
          f"({s['por_severidade']['critica']} críticas, {s['por_severidade']['alta']} altas) · "
          f"economia potencial estimada de até US$ {_m(s['economia_mensal_usd'])}/mês"
          + (f" (R$ {_m(s['economia_mensal_brl'])}/mês ao câmbio configurado"
             f"{' de ' + s['cambio_data'] if s.get('cambio_data') else ''})"
             if s.get("economia_mensal_brl") else ""))
    for aviso in cfg.avisos:
        print(f"⚠️  {aviso}")
    for erro in snapshot.erros:
        print(f"⚠️  {erro['erro']}")
    print("Relatórios: " + " · ".join(caminhos))
    print("Nada foi alterado na conta: o NuvemLimpa só lê e aponta.")
    if s.get("sem_verificacao"):
        print("Erro: nenhuma verificação conseguiu rodar (credencial ausente ou "
              "sem permissão?). Configure um perfil somente-leitura "
              "(aws configure / SSO) e tente de novo.", file=sys.stderr)
        return 2
    if args.strict and snapshot.parcial:
        return 3
    if args.fail_on:
        limite = ORDEM_SEVERIDADE[args.fail_on]
        if any(not a.suprimido and ORDEM_SEVERIDADE[a.severidade] <= limite
               for a in resultado.achados):
            return 1
    return 0


def main(argv: list[str] | None = None) -> int:
    args = _parser().parse_args(argv)
    try:
        if args.comando == "checks":
            return _cmd_checks(args)
        if args.comando == "demo":
            from .demo import carregar_demo

            snapshot, cfg_demo = carregar_demo()
            cfg = carregar_config(args.config) if args.config else cfg_demo
            if args.config and not cfg.regioes_esperadas:
                cfg.regioes_esperadas = cfg_demo.regioes_esperadas
            return _rodar(args, snapshot, cfg)
        if args.comando == "scan":
            from .collectors.aws import coletar_aws

            cfg = carregar_config(args.config)
            snapshot = coletar_aws(args.profile, [args.region], args.all_regions,
                                   incluir_conta=args.incluir_conta)
            return _rodar(args, snapshot, cfg)
    except FileNotFoundError as exc:
        print(f"Erro: arquivo não encontrado: {exc.filename}", file=sys.stderr)
        return 2
    except (ValueError, KeyError) as exc:  # config/baseline inválidos (TOMLDecodeError é ValueError)
        print(f"Erro de configuração/entrada: {exc}", file=sys.stderr)
        return 2
    except Exception as exc:  # erro de execução (credencial ausente etc.)
        print(f"Erro de execução: {exc}", file=sys.stderr)
        print("Dica: configure um perfil somente-leitura (aws configure / SSO) "
              "ou rode `nuvemlimpa demo` para ver como funciona.", file=sys.stderr)
        return 2
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
