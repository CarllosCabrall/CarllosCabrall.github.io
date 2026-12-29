# Automação de certificado — PIMS Connector

Ferramenta interativa em Bash para importar o certificado público do ERP
Protheus no truststore (`cacerts`) do JDK do PIMS Connector, sem o processo
manual de baixar pelo navegador, transferir por WinSCP e montar o `keytool`
na mão.

> Projeto de estudo e automação pessoal, em homologação. Antes de usar em
> produção, valide em ambiente de teste e siga o processo da sua empresa.

## Como usar no servidor

Baixe os dois scripts direto deste repositório, dê permissão e rode:

```bash
mkdir -p ~/atualiza-certificado && cd ~/atualiza-certificado
curl -L -O https://raw.githubusercontent.com/CarllosCabrall/CarllosCabrall.github.io/main/downloads/automacao-certificado-pims/atualiza-certificado.sh
curl -L -O https://raw.githubusercontent.com/CarllosCabrall/CarllosCabrall.github.io/main/downloads/automacao-certificado-pims/importa-certificado-pims.sh
chmod +x atualiza-certificado.sh importa-certificado-pims.sh
./atualiza-certificado.sh
```

O executável pergunta só duas coisas:

1. **Nome do cliente** — apenas um rótulo para o chamado.
2. **URL do web service** — a URL informada pelo suporte/chamado.

Depois ele, sozinho:

- obtém o certificado do endpoint e valida titular, emissor, validade,
  hostname e fingerprint;
- roda um **dry-run primeiro** (nada é alterado) e mostra um resumo simples;
- pede **uma confirmação explícita** (`sim` para importação nova,
  `SUBSTITUIR` para troca de certificado existente);
- faz **backup verificado** do `cacerts` antes de mexer;
- importa com `keytool`, valida o resultado e gera log de auditoria;
- entrega um bloco de texto pronto para colar no chamado.

Enter, EOF ou Ctrl-C cancelam sem alterar nada. Nenhuma importação acontece
sem confirmação.

## Fechando o chamado

Após a importação, reexecute o **Wizard de Diagnóstico** (item WebService do
ERP) para validar a integração. Não é necessário reiniciar o serviço.

## Segurança

- Nenhuma URL de cliente, senha ou segredo está embutido nos scripts.
- A URL colada é reduzida a host:porta; caminho e query são descartados e
  nunca exibidos ou registrados.
- A senha do `cacerts` nunca é perguntada pelo executável interativo. O
  núcleo usa o mecanismo do próprio ambiente (variável `CACERTS_STOREPASS`
  ou `--storepass-file`); sem nenhum dos dois, usa a senha pública de
  fábrica do `cacerts`, com aviso em tela.
- Confira o fingerprint exibido com o suporte na primeira vez.

## Arquivos

| Arquivo | Papel |
|---|---|
| `atualiza-certificado.sh` | Executável interativo (perguntas, dry-run, confirmação, resumo para o chamado) |
| `importa-certificado-pims.sh` | Núcleo: obtenção, validação, backup, importação, teste pós-importação e rollback |

Os dois arquivos precisam ficar **na mesma pasta**.

## Limites honestos

- Aprovado em homologação e em uso real assistido; ainda não é uma
  ferramenta oficial de produção.
- Sem fingerprint informado pelo suporte, a confiança é de primeiro uso
  (TOFU) — por isso o resumo mostra o fingerprint para conferência.
- A disponibilidade do endpoint não prova a saúde interna do ERP; o Wizard
  de Diagnóstico continua sendo a validação final.
