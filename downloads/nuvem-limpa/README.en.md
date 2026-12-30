# ☁️ NuvemLimpa (short English summary)

Read-only AWS scanner in Python with reports in Portuguese. It finds waste
(idle resources costing money) and risk (open ports, unencrypted disks,
databases without backup), estimates savings with visible assumptions, and
ranks recommendations by impact. **It never deletes, stops, changes or
creates anything** — it points, you decide.

```bash
pip install .
nuvemlimpa demo                          # offline, fictional data, no credentials
nuvemlimpa scan --profile my-account     # read-only scan (default region sa-east-1)
nuvemlimpa checks                        # catalog of 26 checks
```

Read-only guarantee in 3 layers: minimal IAM policy (`docs/iam-policy.json`,
enumerated `Describe*`/`List*`/`Get*` only), a runtime allowlist wrapper in
the collectors, and automated tests (AST scan for mutating verbs + policy
cross-check). It reads configuration metadata only — never bucket contents,
database data or secrets. Savings are estimates with stated premises, not a
bill or a promise; it is not a compliance audit.

I'm learning DevOps by building this in public — suggestions are welcome. 🙂
Full documentation in Portuguese: [README.md](README.md). MIT license.
