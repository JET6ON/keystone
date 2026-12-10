# Runbook: CLI login for KEYSTONE

## Why
This org uses AWS's new sign-up experience. Access comes through account access
manager (`AccountFullAccessRole`), not Identity Center permission sets, so
`aws configure sso` reports "No AWS accounts are available to you."
The fix is `aws login`, which issues short-lived, auto-rotating credentials.
No long-term access keys exist anywhere.

## Every session
```bash
aws login --profile keystone-mgmt
eval "$(aws configure export-credentials --profile keystone-mgmt --format env)"
aws sts get-caller-identity   # expect Account 491940297919
```

The `eval` line exports the session as environment variables so Terraform can use it.

## Troubleshooting
| Symptom | Cause | Fix |
|---|---|---|
| `Invalid choice: login` | AWS CLI older than 2.32 | `brew upgrade awscli`, check `which -a aws` |
|
cd ~/code/keystone && git checkout main && git pull
git checkout -b docs/runbook-cli-login
mkdir -p docs/runbooks
cat > docs/runbooks/cli-login.md <<'EOF'
# Runbook: CLI login for KEYSTONE

## Why
This org uses AWS's new sign-up experience. Access comes through account access
manager (`AccountFullAccessRole`), not Identity Center permission sets, so
`aws configure sso` reports "No AWS accounts are available to you."
The fix is `aws login`, which issues short-lived, auto-rotating credentials.
No long-term access keys exist anywhere.

## Every session
```bash
aws login --profile keystone-mgmt
eval "$(aws configure export-credentials --profile keystone-mgmt --format env)"
aws sts get-caller-identity   # expect Account 491940297919
```

The `eval` line exports the session as environment variables so Terraform can use it.

## Troubleshooting
| Symptom | Cause | Fix |
|---|---|---|
| `Invalid choice: login` | AWS CLI older than 2.32 | `brew upgrade awscli`, check `which -a aws` |
| Credentials expired mid-session | Console session ended | Re-run both login lines |
| `No AWS accounts are available` | Used `aws configure sso` | Use `aws login` instead |
| Terraform: no valid credential sources | Skipped the `eval` line | Re-run it in the same terminal |
