# Remote state bootstrap (Terraform + AWS S3)

The moved block renames env to environment without destroying the parameter.

Backend blocks can't use variables, so the bucket is hardcoded here. To reuse this, pass -backend-config=bucket=... at init.

A two-part Terraform setup that stores state remotely in S3 with versioning, encryption and native S3 state locking. Part one bootstraps the bucket. Part two is a small config that uses it as its backend. Locking and recovery were both tested; the output is below.

```
1. state-lab/
├── 01-bootstrap/   creates the state bucket (local state)
└── 02-lab/         uses the bucket as its S3 backend (remote state)
```

Tested with Terraform 1.17.1 and AWS provider 6.x in `us-east-1`. Native S3 locking (`use_lockfile`) needs Terraform 1.10 or later.

## Architecture

```mermaid
flowchart LR
  cli[terraform CLI]
  local[("local terraform.tfstate")]
  subgraph bootstrap["01-bootstrap (local state)"]
    bucket["S3 bucket: versioning, SSE-S3, public access block"]
  end
  subgraph lab["02-lab (remote state)"]
    ssm["3 SSM parameters"]
  end
  cli -->|apply| bucket
  cli -->|apply| ssm
  bootstrap -. state .-> local
  lab -. "state + .tflock" .-> bucket
```

01-bootstrap creates the state bucket and keeps its own state locally, since the bucket can't store state before it exists. 02-lab stores its state and lock file in that bucket.

The backend block hardcodes the bucket name because backend blocks can't use variables. To reuse this setup, leave `bucket` out and pass it at init: `terraform init -backend-config="bucket=<your-bucket>"`.

The `moved` block in 02-lab renames `aws_ssm_parameter.env` to `aws_ssm_parameter.environment`. Without it, Terraform would destroy the old parameter and create a new one.

## What Terraform state is

Terraform keeps a state file that maps each resource in the config to the real object in AWS (for example, `aws_ssm_parameter.owner` to `/state-lab/owner`). Every plan compares three things: the config, the state, and what actually exists. Without state, Terraform can't tell which real objects it manages.

State is sensitive. It stores attribute values in plain text, including secrets, so it never goes in Git (see `.gitignore`) and the bucket is encrypted and private.

By default, state is a local file, `terraform.tfstate`, in the working directory. That breaks down as soon as more than one person or machine runs Terraform: copies drift, and two runs can overwrite each other.

## The backend

`02-lab` uses the S3 backend:

```hcl
backend "s3" {
  bucket       = "tfstate-lab-af3a08db37bd3bff2ca15a9674"
  key          = "state-lab/terraform.tfstate"
  region       = "us-east-1"
  encrypt      = true
  use_lockfile = true
}
```

| Setting | What it does |
| --- | --- |
| `bucket` | The bucket created by `01-bootstrap` |
| `key` | Path of the state object inside the bucket. One key per config |
| `encrypt` | Server-side encryption on the state object |
| `use_lockfile` | Native S3 locking: writes `<key>.tflock` while a run holds the lock. Replaces the older DynamoDB lock table |

### The bucket

`01-bootstrap` creates the bucket with versioning, default encryption and a full public access block. Verified with the AWS CLI:

```
$ aws s3api get-bucket-versioning --bucket $B
{
    "Status": "Enabled"
}

$ aws s3api get-bucket-encryption --bucket $B
...
    "ApplyServerSideEncryptionByDefault": {
        "SSEAlgorithm": "AES256"
    },
...

$ aws s3api get-public-access-block --bucket $B
{
    "PublicAccessBlockConfiguration": {
        "BlockPublicAcls": true,
        "IgnorePublicAcls": true,
        "BlockPublicPolicy": true,
        "RestrictPublicBuckets": true
    }
}
```

- **Versioning** keeps every previous state write. This is the recovery mechanism.
- **Default encryption** (SSE-S3, AES256) encrypts the state at rest.
- **Public access block** stops a bad policy or ACL from exposing the state.

### Why the bootstrap is a separate config

The bucket has to exist before any config can use it as a backend, and a config can't store its state in a bucket it hasn't created yet. So `01-bootstrap` creates the bucket and keeps its own small state locally. `02-lab` (and any future config) only points at the bucket. Destroying `02-lab` never touches the bucket.

The bootstrap state is backed up outside Git. If it is lost, the bucket can be brought back under management with `terraform import`.

## Locking

Only one run can write state at a time. To test it, I held a `terraform apply` at its approval prompt in one terminal and ran `terraform plan` in a second:

```
│ Error: Error acquiring the state lock
│
│ Error message: operation error S3: PutObject, https response error StatusCode: 412,
│ api error PreconditionFailed: At least one of the pre-conditions you specified did not hold
│ Lock Info:
│   ID:        b4b1a895-bab0-0d09-679e-a9496ab7a9b9
│   Path:      tfstate-lab-af3a08db37bd3bff2ca15a9674/state-lab/terraform.tfstate
│   Operation: OperationTypeApply
│   Who:       admin@MacBookPro
│   Version:   1.17.1
│   Created:   2026-12-09 04:56:28.081483 +0000 UTC
```

The 412 is how S3 locking works. Terraform writes the `.tflock` object with a conditional "only if it doesn't exist" request, so the second run's write is rejected while the first run's lock file is there:

```
$ aws s3 ls s3://tfstate-lab-af3a08db37bd3bff2ca15a9674/state-lab/
2026-12-08 23:48:58       4660 terraform.tfstate
2026-12-08 23:56:29        248 terraform.tfstate.tflock
```

With `-lock-timeout=3m`, the second run waited instead of failing, and went ahead once the first apply finished:

```
$ terraform plan -lock-timeout=3m
Acquiring state lock. This may take a few moments...
...
No changes. Your infrastructure matches the configuration.
```

If a run is killed mid-way, the lock can be left behind. Clear it with `terraform force-unlock <LOCK_ID>`, and only after confirming no other run is active.

## How to recover

### Damaged state or a bad write: restore a previous version

Tested by deleting a resource from state on purpose, then restoring the version from before the mistake.

**1. Break it.** After `terraform state rm aws_ssm_parameter.owner`, Terraform no longer knew the parameter existed and planned to create it again, even though it was still in AWS:

```
$ terraform plan
...
  # aws_ssm_parameter.owner will be created
...
Plan: 1 to add, 0 to change, 0 to destroy.
```

**2. Find the last good version.** The top row is the damaged state. The second row is the version from before the `state rm`:

```
$ aws s3api list-object-versions --bucket $B --prefix $K \
    --query "Versions[?Key=='$K'].[VersionId,LastModified,IsLatest]" --output table
+-----------------------------------+-----------------------------+--------+
|  9H5juiF1atxok.msm.a2Pd23hs1sel9x |  2026-12-09T05:13:07+00:00  |  True  |
|  0zr_zIrEBqfFdT9RUa64oiJHcY2gD1.4 |  2026-12-09T05:00:10+00:00  |  False |
|  AyeCB5.5aImOEK5qE.UdU0TF5ScXQVPQ |  2026-12-09T04:48:58+00:00  |  False |
+-----------------------------------+-----------------------------+--------+
```

**3. Check it before restoring.** Download it and confirm `owner` is in it:

```
$ aws s3api get-object --bucket $B --key $K --version-id 0zr_zIrEBqfFdT9RUa64oiJHcY2gD1.4 restore.tfstate
$ grep '"name"' restore.tfstate
      "name": "application",
      "name": "environment",
      "name": "owner",
```

**4. Restore it.** Copying the old version onto the same key makes it the current version again. The damaged version stays in history.

```
$ aws s3api copy-object --bucket $B --key $K \
    --copy-source "$B/$K?versionId=0zr_zIrEBqfFdT9RUa64oiJHcY2gD1.4"
```

**5. Confirm.**

```
$ terraform state list
aws_ssm_parameter.application
aws_ssm_parameter.environment
aws_ssm_parameter.owner

$ terraform plan
No changes. Your infrastructure matches the configuration.
```

Run the restore only when no other Terraform run is active, because `copy-object` doesn't take the state lock. Delete `restore.tfstate` afterwards, since it holds state.

`terraform state push -force restore.tfstate` also works. `-force` is needed because the older file has a lower serial than the current state, and Terraform refuses to push over a newer serial without it.

### Other failures

| Failure | Recovery |
| --- | --- |
| Stale lock after a crashed run | `terraform force-unlock <LOCK_ID>`, after confirming nothing else is running |
| Lost bootstrap state | Restore the backup, or `terraform import` the bucket resources into `01-bootstrap` |
| Bucket deleted | The state goes with it. A production state bucket uses `lifecycle { prevent_destroy = true }` and no `force_destroy`. This lab sets `force_destroy = true` only so cleanup is one command |

## Run it

```bash
cd "1. state-lab/01-bootstrap"
terraform init && terraform apply      # note the state_bucket output

cd ../02-lab
# put the bucket name in the backend block
terraform init
terraform apply
```

## Clean up

```bash
cd "1. state-lab/02-lab" && terraform destroy
cd ../01-bootstrap && terraform destroy
```

Destroy `02-lab` first. Destroying the bootstrap deletes the bucket and every state version in it.
