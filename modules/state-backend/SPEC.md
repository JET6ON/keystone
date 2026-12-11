# Exercise: `modules/state-backend`

**You write this module by hand.** I will review it like a senior engineer in a
PR: what is correct, what is risky, and what an interviewer would ask you about
it. No `main.tf` from me.

Create `main.tf`, `variables.tf`, `outputs.tf`, `versions.tf`, `README.md`.
Delete this file once the module exists.

---

## Why this module exists

Terraform state is the only map from your code to real AWS resources. You proved
that yesterday: you deleted `terraform.tfstate`, and `plan` offered to create a
bucket that already existed, because without state Terraform had no idea the
bucket was already its own. Everything in this module follows from treating that
file as the most critical artifact in the repo.

Four properties make a state backend safe:

**Durable and versioned.** If state is corrupted or truncated mid-write, you
must be able to roll back to the previous object version. This is the answer to
your open question from the journal: for a lost or corrupted state file, restore
the prior S3 object version first and only fall back to `terraform import`,
because import rebuilds one resource at a time and silently loses anything you
forget to import.

**Encrypted with a key you control.** A customer-managed KMS key, not SSE-S3, so
the key policy is an auditable, revocable control surface and so key usage shows
up in CloudTrail. This is the same argument you will make in Phase 8 about model
artifacts: for an ML platform, state and model weights are both high-value
integrity targets, and "who can decrypt this" needs to be a policy you can read.

**Private.** Block Public Access at the bucket level, plus a bucket policy that
refuses plaintext HTTP.

**Locked during writes.** Two concurrent `apply` runs against one state file can
interleave writes and leave state describing infrastructure that does not exist.

## Locking: use S3, not DynamoDB

Terraform 1.10+ supports S3-native locking via `use_lockfile = true` in the
backend block. Terraform writes a small `<key>.tflock` object next to the state
object and relies on S3 conditional writes to make lock acquisition atomic. The
old pattern — a DynamoDB table with an `LockID` hash key — is a second service
to provision, pay for, monitor and explain. We are on Terraform 1.17.3, so:
**no DynamoDB lock table.** If you see one in a tutorial, that tutorial predates
December 2024.

## The contract you must satisfy

`bootstrap/main.tf` already calls this module, so these names are fixed.

Inputs it passes:

| Variable | Type | Notes |
|---|---|---|
| `bucket_name` | `string` | Globally unique. Validate the S3 naming rules. |
| `aws_region` | `string` | `us-east-2`. |
| `kms_key_alias` | `string` | Has a default; `bootstrap` overrides it. |
| `noncurrent_version_expiration_days` | `number` | Has a default. |

Outputs it reads — `bootstrap` will not plan without these:

| Output | Used for |
|---|---|
| `bucket_name` | The `bucket` value in the backend block. |
| `bucket_arn` | Passed to `modules/github-oidc` to scope both roles. |
| `kms_key_arn` | Passed to `modules/github-oidc` for `kms:Decrypt` / `GenerateDataKey`. |
| `kms_key_alias_arn` | Human-friendly reference in docs and runbooks. |

## Requirements checklist

The bucket:

- [ ] Versioning **enabled**.
- [ ] Default encryption: `aws:kms` with your CMK, and `bucket_key_enabled = true`
      (S3 Bucket Keys cut KMS request cost by orders of magnitude — this is a
      real line item on a $20/month budget).
- [ ] Public access blocked on all four settings.
- [ ] Object ownership `BucketOwnerEnforced` (ACLs disabled entirely).
- [ ] A lifecycle rule expiring **noncurrent** versions after N days, plus a rule
      aborting incomplete multipart uploads. Never expire current versions.
- [ ] A bucket policy denying any request where `aws:SecureTransport` is `false`.

The KMS key:

- [ ] Customer-managed, with key rotation enabled.
- [ ] A `deletion_window_in_days` you have actually thought about.
- [ ] An alias.
- [ ] A key policy. The account root must retain administrative access or you
      have created an unmanageable key — this is the one KMS mistake that is not
      recoverable by you.

Module hygiene (every module in this repo):

- [ ] `versions.tf` pins `required_version >= 1.10` and `aws ~> 6.0`.
- [ ] Every variable typed, described, and validated where a wrong value is
      plausible.
- [ ] No `tags` arguments — the provider's `default_tags` handles all four
      required tags.
- [ ] No hard-coded account ID or bucket name.

## Hints, in increasing specificity

Try to get as far as you can before reading the next one.

1. Seven or eight resources, one data source. In provider v6 each bucket
   behaviour is its own resource rather than a block inside `aws_s3_bucket`.
2. The ones you need are: `aws_kms_key`, `aws_kms_alias`, `aws_s3_bucket`,
   `aws_s3_bucket_versioning`,
   `aws_s3_bucket_server_side_encryption_configuration`,
   `aws_s3_bucket_public_access_block`,
   `aws_s3_bucket_ownership_controls`,
   `aws_s3_bucket_lifecycle_configuration`, `aws_s3_bucket_policy`.
3. Build both policies with `data "aws_iam_policy_document"`, not heredoc JSON.
   You get syntax checking, and `terraform fmt` can format it.
4. For the TLS-only statement the effect is `Deny`, the principal is
   `type = "*"` with `identifiers = ["*"]`, and the resources are **both** the
   bucket ARN and `"${bucket_arn}/*"` — a policy that names only one of the two
   leaves half the surface open.
5. For the key policy you need the caller's account ID. Use
   `data "aws_caller_identity" "current"` and build
   `arn:aws:iam::<account>:root`.
6. A `aws_s3_bucket_lifecycle_configuration` rule in provider v6 requires an
   explicit `filter {}` block even when you want it to match every object.

## Checks that must pass before you open the PR

```bash
make fmt
make validate     # bootstrap/ should now validate
make lint
make scan         # checkov and trivy both clean on this module
```

`make scan` is the interesting one. Checkov will have opinions about an S3
bucket. Every finding it raises is either a real gap in your module or a finding
you can justify in one sentence — do not add a skip comment you cannot defend.

## The three mistakes almost everyone makes here

**Hard-coding the bucket name.** S3 bucket names are globally unique across all
AWS accounts, so `keystone-tfstate` is already taken by someone. Derive it from
the account ID in `bootstrap`, pass it in, and the module stays reusable.

**Giving the KMS key a policy that locks you out.** People write a key policy
granting exactly the OIDC roles and nothing else, apply it, and discover they can
no longer administer the key — and no one, including AWS Support, can trivially
fix it. The account root principal stays.

**Letting lifecycle rules eat the state file.** An expiration rule written
against current versions instead of noncurrent versions will delete your live
state on schedule. Read every lifecycle rule twice and ask "does this apply to
the object I am using right now?"

## After it applies

The chicken-and-egg problem: this module creates the bucket that will hold its
own state. So it runs once with a local state file, and then you move that state
into the bucket it just made. `bootstrap/README.md` has the exact sequence.
