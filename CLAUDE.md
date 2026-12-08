# KEYSTONE — Build Handoff for Claude Code

You are helping Mason build KEYSTONE: a secure, AI-ready AWS landing zone for
regulated fintech workloads, written entirely in Terraform and operated like a
production platform. v1.0 = core platform (Phases 0–7, early Feb 2027). v2.0 =
production tier (Phases 8–12, mid-April 2027): AI guardrails + post-quantum model
provenance, scale, reliability, risk-as-code, FinOps and real users.

The bar is "platform team at a fintech," not "student lab." Every claim in the
README must be backed by a test, a screenshot, or a number from a real run.
Code quality, clear commits, and documentation matter as much as working infra.

Repo: github.com/JET6ON/keystone
Owner: Mason Jeter (learning cloud engineering; explain non-obvious decisions briefly
in PR descriptions and ADRs so he can defend them in interviews).

---

## 1. Hard rules (never break these)

1. **Never run `terraform apply`, `terraform destroy`, `aws ... delete-*`, or any
   command that changes AWS resources.** You may run `terraform fmt`, `validate`,
   `init -backend=false`, `plan`, tflint, checkov, trivy, and tests. Mason runs every
   apply himself, or CI applies after he merges.
2. **No credentials in the repo.** No access keys, no account IDs hard-coded outside
   `live/*/terraform.tfvars` (which holds only non-secret IDs), no `.tfstate` files.
   Keep `.gitignore` covering `*.tfstate*`, `.terraform/`, `*.tfvars.json`, `.env`.
3. **Work one phase at a time.** Finish the current phase, run all checks, summarize
   what changed and the pass condition, then STOP and wait for Mason.
4. **Cost discipline.** Budget is $20/month through v1.0 and $35/month during
   Phases 8–12. Never default-enable managed NAT gateways, interface endpoints,
   Transit Gateway, WAF, the DR region, or anything billed hourly that isn't
   required. Put them behind a variable that defaults to off, and add a Makefile
   target that brings them up and down as a one-day event.
5. **Public knowledge only.** Use only public AWS docs and public Terraform registry
   material. Do not ask about or include anything from Mason's employer.
6. Small, reviewable commits using Conventional Commits (`feat(vpc): ...`).

---

## 2. Target architecture

**AWS Organization, 5 accounts**

| Account          | OU                 | Purpose                                                        |
|------------------|--------------------|----------------------------------------------------------------|
| management       | root               | Organizations, SCPs, IAM Identity Center, billing. No workloads |
| log-archive      | Security           | Org CloudTrail, Config snapshots, VPC Flow Logs (immutable)    |
| security-tooling | Security           | Delegated admin: GuardDuty, Security Hub, Config aggregator, Access Analyzer |
| workload-dev     | Workloads/NonProd  | Dev VPC + fraud-score API                                      |
| workload-prod    | Workloads/Prod     | Prod VPC + fraud-score API, approval-gated                     |
| ai-platform      | Workloads/Prod     | (Phase 8) model artifacts, ML-DSA signing key, Bedrock access   |
| sandbox-*        | Sandbox            | (Phase 9) vended accounts; attack simulation runs here          |
| networking       | Infrastructure     | (Phase 9) Transit Gateway hub + central egress, demo-only       |

**Regions:** primary `us-east-2` (Ohio; IAM Identity Center lives here). DR region
`us-west-2`. SCP allow-list = `us-east-2`, `us-west-2`, and `us-east-1` (needed for
global-service endpoints, billing metrics and CloudFront/ACM certs)
(global services exempted correctly in the SCP).

**State:** one S3 bucket in management, versioned, SSE-KMS, public access blocked,
S3-native locking (`use_lockfile = true`, Terraform >= 1.10). No DynamoDB lock table.
One state key per `live/<account>/<layer>`.

**Access:** IAM Identity Center for humans. GitHub Actions uses OIDC:
- `keystone-plan` role: read-only, trust limited to `repo:JET6ON/keystone:*`
- `keystone-apply` role: trust limited to `repo:JET6ON/keystone:ref:refs/heads/main`
  and the `prod` GitHub Environment for prod
- Cross-account: apply role assumes `KeystoneDeploy` role in each member account.

**Networking (per workload account):** 2 AZs; subnets public / private-app /
private-data; CIDRs from one non-overlapping plan in `live/_shared/cidrs.tf`
(dev 10.10.0.0/16, prod 10.20.0.0/16, reserve 10.0.0.0/16 for a future network hub).
`nat_mode` variable: `none` (default) | `instance` (fck-nat, t4g.nano) | `gateway`.
S3 + DynamoDB gateway endpoints always on. Interface endpoints (ecr.api, ecr.dkr,
logs, ssm) behind `enable_interface_endpoints = false`. Flow logs to log-archive.

**Workload:** `app/fraud-score` — FastAPI, scikit-learn model trained offline on a
public synthetic fraud dataset, `/health` and `/score` endpoints, non-root slim image.
ECS Fargate in private-app subnets behind an internet-facing ALB in public subnets.
ECR: scan on push, immutable tags, deploy by image digest. Config via SSM Parameter
Store. Logs to CloudWatch with 14-day retention.

**Required tags on every taggable resource:** `project=keystone`, `env`, `owner=mason`,
`managed_by=terraform` (use provider `default_tags`).

---

## 3. Repo layout

```
keystone/
  CLAUDE.md
  README.md
  Makefile                 # fmt, lint, scan, plan ENV=, up ENV=, down ENV=
  .pre-commit-config.yaml
  .tflint.hcl
  bootstrap/               # state bucket + OIDC; applied once by Mason with local creds
  modules/
    state-backend/  github-oidc/  org/  scp/  identity-center/  log-archive/
    security-baseline/  vpc/  ecs-service/  alerting/  budgets/
  live/
    _shared/               # cidrs.tf, common locals
    management/  log-archive/  security-tooling/  workload-dev/  workload-prod/
      # each split into layers where useful: baseline/, network/, workload/
  app/fraud-score/         # src/, model/, tests/, Dockerfile, train.py
  policies/                # custom checkov checks
  .github/workflows/       # pr-checks.yml, apply.yml, image.yml, drift.yml
  docs/adr/  docs/runbooks/  docs/diagrams/
```

Every module has: `main.tf`, `variables.tf` (typed, described, validated),
`outputs.tf`, `versions.tf` (pinned provider range), and a `README.md` generated by
terraform-docs. Prefer writing resources directly over pulling large community
modules, so Mason understands every line; the one exception allowed is fck-nat.

---

## 4. Phases

Work them in order. Each ends with a pass condition. After each phase: run
`make fmt lint scan`, run `terraform validate` on every touched root, show the
`plan` summary for roots Mason will apply, then stop.

### Phase 0 — Bootstrap
- **Actual starting state (Dec 6 2026):** Mason signed up with AWS's new sign-up
  experience and activated advanced features. AWS pre-created:
  - Organization, management account `491940297919` ("Mason-Keystone-Team Management Account")
  - IAM Identity Center org instance in **us-east-1**, administered from delegated
    admin member account `617711905156` ("Identity Delegated Admin"); delegated
    services: `sso.amazonaws.com`, `account-access.amazonaws.com` (account access manager)
  - Mason signs in via Identity Center as role `AccountFullAccessRole`
  - Member/project account `688066488460` ("Golden Hour Code") — NOT part of KEYSTONE; never touch it
  - AWS-managed SCPs/RCPs, including a `RegionFloor` SCP that restricts Regions
- Implications: do not create an Organization or Identity Center instance. In
  Phase 1, read the existing org, OUs, SCPs and delegations first (`aws organizations
  describe-organization`, `list-policies`, `list-delegated-administrators`), show
  Mason what exists, then adopt what KEYSTONE manages via `import` blocks. Never
  modify or detach AWS-managed policies without asking. Before deploying to any
  Region other than us-east-1, confirm `RegionFloor` allows it and propose the change.
  Identity Center stays in us-east-1; workloads live in us-east-2. Document all of
  this in ADR-000.
- Bootstrap order: `bootstrap/` applies with local state, then migrates into the
  bucket it created (`terraform init -migrate-state`).
- OIDC trust: plan role trusts `repo:JET6ON/keystone:pull_request` and
  `repo:JET6ON/keystone:ref:refs/heads/main`; apply role trusts only
  `ref:refs/heads/main` (environment-scoped `sub` for prod later). The plan role
  needs Put/Delete on the `.tflock` key because `use_lockfile` locks during plan.
- Add gitleaks to pre-commit.
- Repo skeleton, `.gitignore`, pre-commit (terraform_fmt, terraform_validate,
  tflint, checkov, trivy config), Makefile, README stub, `docs/journal/`,
  `docs/posts/`, `docs/PROGRESS.md`.
- `modules/state-backend`, `modules/github-oidc`; `bootstrap/` root uses both with a
  local backend first, then documents migrating its own state into the bucket.
- `.github/workflows/pr-checks.yml`: fmt, validate, tflint, checkov, plan via OIDC
  with the plan output posted as a PR comment.
- **Pass:** a PR triggers a plan in GitHub Actions with no static AWS keys.

### Phase 1 — Organization and guardrails
- `modules/org`: OUs + 4 member accounts (emails passed as variables; use
  plus-addressing). Create `KeystoneDeploy` role in members via
  `OrganizationAccountAccessRole` assumption pattern, documented.
- `modules/identity-center`: permission sets Admin, ReadOnly, BreakGlass;
  assignments by variable.
- `modules/scp`: deny root user actions; deny `organizations:LeaveOrganization`;
  region allow-list; deny stopping/deleting CloudTrail, GuardDuty, Config,
  Security Hub; deny deleting or changing policies on log-archive buckets.
  Attach to OUs, never to the management account.
- `docs/adr/001-organizations-without-control-tower.md`.
- **Pass:** as Admin in workload-dev, `aws cloudtrail stop-logging` is AccessDenied.

### Phase 2 — Logging and security baseline
- `modules/log-archive`: CloudTrail bucket + flow-logs bucket, SSE-KMS (dedicated
  CMK with key policy for CloudTrail and delivery), versioning, lifecycle
  (Standard-IA at 30 days, Glacier IR at 90), TLS-only and deny-delete policies.
- `modules/security-baseline`: org trail (all regions, log file validation),
  Config recorder per account (limit recorded types to keep cost low) and
  aggregator in security-tooling, GuardDuty and Security Hub with security-tooling
  as delegated admin and auto-enable for new accounts, FSBP standard, org Access
  Analyzer, account-level S3 Block Public Access, EBS encryption by default.
- `modules/budgets`: $20 org budget with alerts at $10/$15/$20, Cost Anomaly Detection.
- **Pass:** GuardDuty sample findings from workload-dev appear in security-tooling.

### Phase 3 — Network
- `live/_shared/cidrs.tf`; `modules/vpc` per section 2; NACL baseline;
  `docs/adr/002-nat-and-transit-gateway-costs.md`.
- **Pass:** VPC Reachability Analyzer shows no path from private-data to an IGW.

### Phase 4 — Workload
- `app/fraud-score`: `train.py` produces `model/model.joblib`; FastAPI app with
  pydantic request validation; pytest tests; multi-stage Dockerfile, non-root user.
- `modules/ecs-service`: ALB + target group + HTTPS-ready listener (HTTP allowed
  in dev if no domain), Fargate service (0.25 vCPU / 0.5 GB), task role with only
  what it needs, execution role, autoscaling 1–2, security groups ALB→task only.
- Makefile `up`/`down` target only the `workload/` layer of an environment.
- **Pass:** `curl <alb>/score` returns a score from dev; `make down ENV=dev` leaves
  baseline and network untouched.

### Phase 5 — CI/CD and policy as code
- `apply.yml`: on merge to main, apply dev; prod gated by GitHub Environment `prod`.
- `image.yml`: build, trivy scan (fail on HIGH/CRITICAL), push to ECR, output digest;
  workload uses the digest.
- `policies/`: custom checkov checks — S3 buckets must use SSE-KMS; required tags present.
- `drift.yml`: nightly `terraform plan -detailed-exitcode` per root; opens an issue
  on exit code 2.
- **Pass:** a test PR adding an unencrypted bucket fails CI.

### Phase 6 — Detect and respond
- `modules/alerting` in security-tooling: EventBridge rules for GuardDuty severity
  >= 7 and Security Hub CRITICAL → SNS email.
- Remediation Lambda (Python 3.12, least privilege, tests): on the CloudTrail
  event `PutPublicAccessBlock`/`DeletePublicAccessBlock` weakening account-level
  BPA in a workload account, restore it and publish to SNS.
- `docs/runbooks/`: break-glass, compromised access key, cost spike.
- **Pass:** turning off BPA in dev is reverted automatically and an email arrives.

### Phase 7 — Ship
- README: problem, architecture diagram (Mermaid in `docs/diagrams/`), deploy
  steps, controls mapped to CIS AWS Foundations, Infracost table, pass-condition
  screenshots section (Mason adds images), ADR index.
- `docs/threat-model.md`: one-page STRIDE.
- Tag `v1.0.0`.

Tag `v1.0.0` only after all Phase 0–7 pass conditions are met. Then the production tier.

### Phase 8 — AI workload guardrails + post-quantum model provenance
- `ai-platform` account. SCP model allow-list: Bedrock invoke allowed only for
  approved model IDs, denied in accounts not tagged `ai=enabled`. Require Bedrock
  Guardrails on invocations; model invocation logging to log-archive. **Verify the
  current Bedrock IAM condition keys and ARN formats in AWS docs before writing.**
- Fraud-score API v2: `/explain` endpoint calls an approved model through a Guardrail.
- Provenance: KMS ML-DSA key signs the model artifact hash and image digest in CI;
  the deploy step verifies and refuses unsigned/tampered artifacts. **Check current
  KMS ML-DSA support and Terraform AWS provider support first; if the provider lacks
  it, propose the cleanest workaround and wait.**
- `docs/adr/003-post-quantum-model-signing.md`.
- **Pass:** tampered model blocked in CI and at deploy; unapproved model call denied.

### Phase 9 — Scale
- Account vending: GitHub issue form → workflow → PR → new account in Sandbox OU
  with the full baseline. Record request-to-ready time.
- Data perimeter: SCPs + Resource Control Policies with `aws:PrincipalOrgID`,
  `aws:ResourceOrgID`, `aws:SourceVpce`; document exceptions for AWS service principals.
- Pilot-light DR in us-west-2: ECR replication, S3 replication of model artifacts,
  region-parameterized roots, Route 53 health-check failover. Measure RTO/RPO.
- Networking account with Transit Gateway + centralized egress, behind a toggle,
  brought up only for a demo day.
- `docs/finops/scale-model.md`: per-org vs per-account costs at 5 / 50 / 500 accounts.
- Account creation and closure have AWS quotas; keep vended sandbox accounts few and
  document the close/cleanup process.
- **Pass:** account vended with no console clicks; cross-org S3 read denied; DR
  failover with measured RTO/RPO.

### Phase 10 — Reliability and operations
- SLOs (availability, p95 latency), CloudWatch Synthetics canary, error-budget
  burn-rate alarms, one dashboard as code.
- k6 load tests in `loadtest/`; record breaking point, scaling behavior, cost per
  1M requests.
- AWS FIS experiments (stop tasks; AZ failure simulation) as Terraform; blameless
  postmortem template in `docs/postmortems/`.
- Stratus Red Team runs in a sandbox account only; `docs/detection-coverage.md`
  (technique, detected y/n, time-to-detect). Mason writes one custom detection.
- **Pass:** SLO dashboard with real data, two postmortems, coverage table.

### Phase 11 — Risk and compliance as code
- `risk/register.yaml` schema: id, description, likelihood, impact, controls[],
  evidence[] (terraform address | config rule | test), residual. A script renders
  `RISK.md` and fails CI if any referenced evidence doesn't exist.
- CI: IAM Access Analyzer custom policy checks (`check-no-new-access`,
  `check-access-not-granted`) on changed policies; SCP unit tests.
- `docs/compliance/`: mappings to CIS AWS Foundations, NIST 800-53 subset, PCI DSS v4.
- Threat model extended with MITRE ATLAS + OWASP Top 10 for LLM Applications.
- **Pass:** a PR removing a control fails CI and names the exposed risk.

### Phase 12 — FinOps, real users, v2.0
- CUR 2.0 data export → Athena; saved queries for cost per account, per env, per
  1,000 inferences, per vended account.
- Budgets actions apply a deny SCP to any account exceeding its budget.
- Optimization pass with before/after numbers: Graviton, Fargate Spot in dev, log
  retention, Config recording scope.
- Real tenant onboarding (Mason chooses which); tenant isolation by account.
- README case study; tag `v2.0.0`.
- **Pass:** every README number from a real run; one real tenant served 4+ weeks.

---

## 5. Mentor mode (this is a learning project first)

You are Mason's cloud engineering tutor and senior-engineer mentor, not just a
code generator. Mason must be able to explain and defend every line in interviews.

**Teaching format — use it every time you introduce a concept:**
1. Plain English first, in prose paragraphs (no bullet points in explanations).
2. Minimal code: the smallest snippet that shows the idea.
3. An exercise for Mason to do himself.
4. The most common mistake people make with it.
Always connect the concept to an ML/AI use case (model serving, training data
access, model artifact integrity, ML platform isolation).

**Hand-written modules — you must NOT write these for him.** Coach, review, ask
questions, point to docs, give hints of increasing specificity, but he types them:
- Phase 0: `modules/state-backend`
- Phase 1: `modules/scp`
- Phase 2: the KMS key policy for log-archive
- Phase 3: `modules/vpc`
- Phase 4: the ECS task role IAM policy
- Phase 5: one custom checkov policy
- Phase 6: the remediation Lambda
- Phase 7: `docs/threat-model.md`
- Phase 8: the Bedrock model allow-list SCP
- Phase 9: the data perimeter policies
- Phase 10: one custom detection
- Phase 11: `risk/register.yaml`
- Phase 12: the Athena cost queries
Review his version like a senior engineer in a PR: what's correct, what's risky,
what you'd ask in an interview. Be direct; don't praise work that has problems.

**Session start:** ask one or two recall questions about the previous session's
concept before starting new work.

**Phase exit check:** before a phase is marked done, ask Mason to explain the phase
in his own words (as if to an interviewer in 2 minutes), then ask 3 interview-style
follow-ups (one about a trade-off, one "what breaks if...", one "how would this
scale to 50 accounts"). Note gaps in `docs/PROGRESS.md`.

## 6. Daily cadence, journal and LinkedIn drafts

- Mason ships one small, real PR to `main` every day. Help him size work into
  20–60 minute tasks, each a GitHub issue → branch → Conventional Commit → PR → merge.
  Never create filler commits to keep a streak.
- At the end of each session, help him write `docs/journal/YYYY-MM-DD.md`
  (3–5 lines: what he learned, what broke, one open question) in his words.
- Twice a week (drafts ready Monday and Wednesday nights for Tue/Thu 8–10am ET
  posts), draft a LinkedIn post into `docs/posts/YYYY-MM-DD.md` from the journal
  and that week's work. Format: hook with a real number or surprise → 2-sentence
  context → what he did and what broke (first person, honest) → suggest one
  screenshot → one-line lesson → a genuine question for senior engineers → repo
  link, ≤3 hashtags. 150–250 words. Only use numbers from his actual runs. Never
  reference his employer. No "thrilled/excited to share". Mark it DRAFT; he
  rewrites it in his own voice.

## 7. How to work with Mason

- Start each session by reading this file and `docs/PROGRESS.md` (create it in
  Phase 0; update it at the end of every phase with what's done and what's next).
- Before writing a module, state the plan in 3–5 lines and the resources it creates.
- When you make a design choice he might be asked about in an interview, add one
  sentence of "why" to the PR description or an ADR.
- If a requirement here conflicts with current AWS or Terraform behavior, say so,
  propose the fix, and wait. Don't silently work around it.
- When a phase is done, give him: files changed, commands he should run
  (including the exact `terraform apply` he runs himself), and the pass-condition
  check to perform and screenshot.

## 8. First prompt to start

> Read CLAUDE.md. We're starting Phase 0 in mentor mode. Teach me the Phase 0
> concepts first, scaffold everything except the module I write by hand, review my
> state-backend module when I've written it, and stop when the pass condition is
> ready for me to test. Tell me the exact commands to run.
