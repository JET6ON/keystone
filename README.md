# KEYSTONE

A secure, AI-ready AWS landing zone for regulated fintech workloads, built
entirely in Terraform and operated like a production platform.

> **Status: Phase 0 of 12.** This README is a stub; it gets filled in during
> Phase 7 with the architecture diagram, the CIS control mapping, Infracost
> numbers and pass-condition screenshots. Every number in it will come from a
> real run.

## What this is

Five AWS accounts in one Organization, with guardrails, centralised immutable
logging, a security baseline, a private-subnet fraud-scoring API on ECS
Fargate, and CI/CD that cannot deploy with a static access key. v2.0 adds AI
workload guardrails with post-quantum model provenance, account vending, a data
perimeter, SLOs, risk-as-code and FinOps.

Budget: **$20/month** through v1.0. Anything billed hourly sits behind a
variable that defaults to off.

## Repo layout

```
bootstrap/     state bucket + GitHub OIDC; applied once, by hand
modules/       hand-written Terraform modules, one concern each
live/          root modules per account, split into baseline/network/workload
app/           the fraud-score service
policies/      custom checkov checks
docs/          ADRs, runbooks, diagrams, journal, LinkedIn drafts
```

## Getting started

Install the toolchain and the git hooks:

```bash
make tools
pre-commit install
```

Authenticate. Local development uses an `aws login` browser session on the
`keystone-mgmt` profile — not static keys, and not `aws sso login`:

```bash
make login     # aws login --profile keystone-mgmt
make whoami    # should print the management account, 491940297919
```

Run everything CI runs:

```bash
make check     # fmt-check + validate + lint + scan
```

Plan a root:

```bash
make plan ROOT=bootstrap
```

`make up ENV=dev` / `make down ENV=dev` deliberately touch only the workload
layer of an environment, so the hourly-billed parts can come and go while
baseline and network stay put. They arrive in Phase 4.

## Regions

| Region | Role |
|---|---|
| `us-east-2` | Primary. The only region this org's SCPs leave fully usable. |
| `us-east-1` | Global services only — IAM, Identity Center, billing, CloudFront/ACM. |
| `us-west-2` | Severely restricted by an inherited SCP; see ADR-000. |

## Decisions

See [`docs/adr/`](docs/adr/). Start with
[ADR-000](docs/adr/000-adopting-a-pre-created-organization.md) — it documents
the organization AWS pre-created and the region constraints that follow from it.

Progress and open questions: [`docs/PROGRESS.md`](docs/PROGRESS.md).
