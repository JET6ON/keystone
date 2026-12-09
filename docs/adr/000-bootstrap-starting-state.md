# ADR-000: Starting state and bootstrap exceptions

**Status:** Accepted · **Date:** 2026-12-08

## Context
I signed up using AWS's new sign-up experience and activated advanced features.
AWS pre-created parts of a landing zone before any Terraform existed:
- An AWS Organization with management account 491940297919
- IAM Identity Center (organization instance) in us-east-1, administered from a
  delegated admin member account ("Identity Delegated Admin")
- Account access manager, which signs me in as `AccountFullAccessRole`
- AWS-managed guardrail policies, including a `RegionFloor` SCP
- A separate project account ("Golden Hour Code") that is
cd ~/code/keystone && git checkout main && git pull
git checkout -b docs/adr-000
mkdir -p docs/adr
cat > docs/adr/000-bootstrap-starting-state.md <<'EOF'
# ADR-000: Starting state and bootstrap exceptions

**Status:** Accepted · **Date:** 2026-12-08

## Context
I signed up using AWS's new sign-up experience and activated advanced features.
AWS pre-created parts of a landing zone before any Terraform existed:
- An AWS Organization with management account 491940297919
- IAM Identity Center (organization instance) in us-east-1, administered from a
  delegated admin member account ("Identity Delegated Admin")
- Account access manager, which signs me in as `AccountFullAccessRole`
- AWS-managed guardrail policies, including a `RegionFloor` SCP
- A separate project account ("Golden Hour Code") that is out of scope for KEYSTONE

## Decision
- Adopt the existing Organization and Identity Center instead of recreating them.
  Phase 1 reads the current state first, then brings KEYSTONE-owned resources under
  Terraform with `import` blocks.
- Keep Identity Center in us-east-1 (its delegated admin role must be used there);
  run workloads in us-east-2 and DR in us-west-2.
- Never modify AWS-managed policies or the out-of-scope project account without an ADR.
- Use `aws login` for short-lived CLI credentials. No long-term access keys exist.

## Consequences
- Fewer resources created by hand, but Terraform must import, not create, the org.
- RegionFloor must be checked and updated before deploying outside us-east-1.
- Bootstrap exceptions (budget, org, Identity Center) are documented here so the
  platform can be rebuilt and audited.
