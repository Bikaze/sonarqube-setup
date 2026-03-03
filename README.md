# SonarQube on AWS — Terraform + Docker Compose

A complete, production-ready SonarQube deployment on an AWS EC2 instance using Terraform for infrastructure provisioning, Docker Compose for container orchestration, and GitHub Actions reusable workflows for automated code quality scanning across multiple repositories.

---

## Table of Contents

1. [Architecture Overview](#architecture-overview)
2. [Prerequisites](#prerequisites)
3. [Quick Start](#quick-start)
4. [Makefile Reference](#makefile-reference)
5. [Lifecycle: Stop, Start, Destroy, Restore](#lifecycle-stop-start-destroy-restore)
6. [Cost Estimates](#cost-estimates)
7. [Shared Workflows Setup](#shared-workflows-setup)
8. [SonarQube Configuration](#sonarqube-configuration)
9. [Quality Gate Reference](#quality-gate-reference)
10. [Makefile vs Bash — A Primer](#makefile-vs-bash--a-primer)
11. [Operational Rules](#operational-rules)
12. [Troubleshooting](#troubleshooting)

---

## Architecture Overview

```
AWS (eu-west-1)
├── EC2 t3.medium (2 vCPU / 4 GB RAM)
│   ├── Root EBS 20 GB gp3      ← OS + Docker engine (stateless)
│   └── Data EBS 100 GB gp3     ← All persistent data (snapshotted)
│       ├── /mnt/sonarqube/postgres    ← PostgreSQL data files
│       ├── /mnt/sonarqube/data        ← SonarQube analyses + config
│       ├── /mnt/sonarqube/extensions  ← SonarQube plugins
│       └── /mnt/sonarqube/logs        ← SonarQube logs
├── Elastic IP                  ← Stable public IP (survives stop/start)
└── Security Group              ← Port 9000 (web UI), 22 (SSH)

Docker Compose (on EC2)
├── sonarqube:10.4-community    ← Port 9000
└── postgres:15-alpine          ← Internal only

GitHub
├── Org secret:   SONAR_TOKEN     ← Global Analysis token (written by Makefile)
└── Org variable: SONAR_HOST_URL  ← http://<EIP>:9000 (written by Makefile)
```

### Key Design Decisions

| Decision | Rationale |
|---|---|
| Two EBS volumes | Root is stateless (safe to lose on EC2 replace). Data volume is the single source of truth for all state. One volume = one snapshot = complete restore. |
| Elastic IP | Same URL survives stop/start cycles. `SONAR_HOST_URL` requires no update after restart. |
| `http` data source health gate | Polls `api/system/status` until `status=UP`. No `time_sleep` guessing. Configures SonarQube only when it's actually ready. |
| `installed_version` on provider | Prevents `terraform plan` from calling the SonarQube API at plan time when the EC2 doesn't exist yet. Mandatory for bootstrapping. |
| Stop-before-destroy | Gives PostgreSQL time to write a clean shutdown checkpoint. Snapshot is application-consistent, not crash-consistent. |
| Makefile as orchestrator | Self-documenting `make help`, dependency ordering, scripts for complex logic. |

---

## Prerequisites

| Tool | Version | Install |
|---|---|---|
| Terraform | >= 1.5.0 | installed automatically by `make setup` |
| AWS CLI v2 | >= 2.x | installed automatically by `make setup` |
| GitHub CLI | >= 2.x | installed automatically by `make setup` |
| `make` | any | `sudo apt install make` (needed to run `make setup`) |
| `curl` / `ssh` | any | installed automatically by `make setup` |
| `aws` credentials | Configured | `aws configure` or env vars |
| EC2 key pair | `bkz-002-work` | Must exist in your AWS account |
| SSH private key | `~/.ssh/id_ed25519` | Used by `make ssh` and `make logs` |

### Automated installation (Ubuntu 24.04)

`scripts/setup-tools.sh` checks all of the above tools, fetches the **latest stable version** of each from the GitHub Releases API at runtime (never hardcoded), and installs or upgrades any that are missing.

```bash
# First-time bootstrap (before make is available)
chmod +x scripts/setup-tools.sh
./scripts/setup-tools.sh

# Subsequent calls (once make is installed)
make setup        # check and install any missing tools
make setup-check  # check only — no installs, no sudo required
```

What `setup-tools.sh` covers:

| Check | Action if missing/outdated |
|---|---|
| OS detection | Warns if not Ubuntu 24.04 |
| APT prereqs (`curl`, `make`, `unzip`, `jq`, etc.) | Installs via apt |
| Terraform | Installs via HashiCorp apt repo |
| AWS CLI v2 | Downloads official installer (arch-aware: x86_64 / aarch64) |
| GitHub CLI | Installs via `cli.github.com` apt repo |
| `~/.ssh/id_ed25519` | Reports missing or wrong permissions (600) |
| AWS credentials | Runs `aws sts get-caller-identity` and prints account/user |
| GitHub auth | Runs `gh auth status` and prints authenticated username |

---

## Quick Start

```bash
# 1. Clone and enter the project
cd sonarqube-setup

# 2. Bootstrap local tools (first time only — installs terraform, aws cli, gh cli)
chmod +x scripts/setup-tools.sh
./scripts/setup-tools.sh

# 3. Configure credentials (if not already done)
aws configure          # AWS access key + secret + region (eu-west-1)
gh auth login          # GitHub CLI — needs 'admin:org' scope

# 4. Initialise Terraform
make init

# 5. Preview what will be created (no AWS changes)
make plan

# 6. Deploy everything + configure GitHub org
make deploy ORG=my-github-org

# 7. Verify — open in browser
terraform output sonarqube_url
# → http://<elastic-ip>:9000
```

Login with `admin` / the value of `var.sonarqube_admin_password` (default: `SonarAdmin123!`).

> **Change the default password** in `variables.tf` before your first deploy.

---

## Makefile Reference

Run `make help` at any time to see all available targets.

```
make help                         Show this help
make setup                        Check and install all required local tools (Ubuntu 24.04)
make setup-check                  Check tools only — no installs, no sudo
make init                         Initialise Terraform providers
make plan                         Preview infrastructure changes
make deploy    ORG=<org>          Deploy + configure SonarQube + set GitHub secrets
make stop                         Stop EC2 (saves compute costs)
make start     ORG=<org>          Start stopped EC2 + re-sync GitHub
make destroy   ORG=<org>          Stop → snapshot → destroy all infra
make restore   ORG=<org>          Rebuild from latest sonarqube-data snapshot
make snapshot                     Ad-hoc backup: stop → snapshot → restart
make sync-github ORG=<org>        Re-sync SONAR_TOKEN + SONAR_HOST_URL to GitHub
make output                       Show all Terraform outputs
make ssh                          SSH into the server
make logs                         Tail SonarQube logs via SSH
```

---

## Lifecycle: Stop, Start, Destroy, Restore

### Scenario 1: Planned short-term downtime (nights/weekends)

**Use `make stop` + `make start`** — no snapshot, no infrastructure changes.

```
     make stop
     │
     ├── EC2 stop-instances
     └── wait instance-stopped
         └── Docker Compose shuts down gracefully
             └── PostgreSQL writes clean checkpoint
```

```
     make start ORG=my-org
     │
     ├── EC2 start-instances
     ├── wait instance-running
     │   └── Docker Compose restarts (restart: unless-stopped)
     └── GitHub sync (SONAR_HOST_URL confirmed current)
```

**Costs during stop:**
- EC2 compute: $0 (no billing when stopped)
- EBS 120 GB: ~$0.32/day
- Elastic IP: ~$0.12/day
- **Total: ~$0.44/day** vs ~$1.11/day when running (t3.medium 24/7)

---

### Scenario 2: Long-term downtime or full teardown

**Use `make destroy`** — data is preserved in an EBS snapshot, all other resources are deleted.

```
     make destroy ORG=my-org
     │
     ├── [1/3] scripts/stop.sh
     │       └── EC2 stopped (PostgreSQL checkpoint written)
     │
     ├── [2/3] terraform destroy
     │       └── terraform_data.snapshot_before_destroy (destroy provisioner)
     │               ├── aws ec2 create-snapshot
     │               │     Tag: Name=sonarqube-data
     │               │     Tag: sonarqube-backup=true
     │               └── aws ec2 wait snapshot-completed ← BLOCKS until done
     │
     └── [3/3] gh variable delete SONAR_HOST_URL
```

After destroy:
- All EC2, EBS, EIP, SG resources: **deleted** ($0 ongoing)
- EBS snapshot (~50 GB of actual data): **~$2.50/month**

---

### Scenario 3: Restore from snapshot

**Use `make restore`** — finds the most recent snapshot tagged `sonarqube-data` and rebuilds.

```
     make restore ORG=my-org
     │
     ├── aws ec2 describe-snapshots (finds latest, tags sonarqube-backup=true)
     ├── terraform apply -var="restore_from_snapshot=true"
     │       ├── aws_ebs_volume with snapshot_id = <latest-snap>
     │       ├── aws_instance (new EC2, same config)
     │       ├── aws_eip (new EIP allocated)
     │       └── SonarQube health gate passes
     │           └── sonarqube_* provider resources verify config
     └── GitHub sync (SONAR_HOST_URL updated with new EIP)
```

**What survives across destroy/restore:**
- ✅ All SonarQube projects, analyses, history, quality gates
- ✅ All users, tokens, settings
- ✅ All plugins/extensions
- ✅ All PostgreSQL data

**What changes:**
- ⚠️ Elastic IP address (new EIP allocated unless you pre-allocate manually)
- `make restore` auto-updates `SONAR_HOST_URL` in GitHub org variables

---

### Scenario 4: Ad-hoc backup without downtime impact

**Use `make snapshot`** — stops briefly, snapshots, restarts. Infrastructure stays intact.

```
     make snapshot
     │
     ├── [1/4] Stop EC2
     ├── [2/4] aws ec2 create-snapshot + wait snapshot-completed
     ├── [3/4] Start EC2
     └── [4/4] Print snapshot ID
```

---

## Cost Estimates

All prices are AWS eu-west-1 on-demand. Effective **February 2024**, all public IPv4 addresses cost $0.005/hr regardless of attached/running state.

### t3.medium on-demand: $0.0464/hr  (2 vCPU / 4 GB RAM)

| Component | 24/7 (730 hrs) | 8 hrs/day, 22 weekdays (176 hrs) |
|---|---|---|
| EC2 t3.medium | $33.87 | $8.17 |
| EBS 20 GB root (gp3 @ $0.08/GB) | $1.60 | $1.60 |
| EBS 100 GB data (gp3 @ $0.08/GB) | $8.00 | $8.00 |
| Elastic IP ($0.005/hr running + idle) | $3.65 | ~$2.90 |
| EBS snapshot ~50 GB ($0.05/GB) | ~$2.50 | ~$2.50 |
| Data transfer out (< 100 GB free) | ~$0.00 | ~$0.00 |
| **Monthly total** | **~$49.62** | **~$23.17** |

### Cost while instance is stopped (but not destroyed)

| Component | Daily cost |
|---|---|
| EC2 compute | $0.00 |
| EBS 120 GB | ~$0.32 |
| Elastic IP | ~$0.12 |
| **Total per day stopped** | **~$0.44** |

### Cost while fully destroyed (snapshot only)

| Component | Monthly cost |
|---|---|
| EBS snapshot ~50 GB | ~$2.50 |
| Everything else | $0.00 |
| **Total while destroyed** | **~$2.50/month** |

> **Recommended workflow for cost efficiency:**  
> Use `make stop` on evenings/weekends.  
> Use `make destroy` for vacations / sprint breaks.  
> Use `make restore` when resuming.

---

## Shared Workflows Setup

The `shared-workflows` repository provides three reusable GitHub Actions workflows. Any repository in your org calls them with `secrets: inherit` — no per-repo credential setup required.

### How secrets flow

```
GitHub Org
├── Org secret:   SONAR_TOKEN          ← set by `make deploy`
└── Org variable: SONAR_HOST_URL       ← set by `make deploy`
                          │
         secrets: inherit │ forwards both to called workflow
                          ↓
   shared-workflows/sonar-python.yml   ← has access to both
```

> **Critical:** Secrets stored on the `shared-workflows` repo itself are NOT
> automatically available to callers. Org-level secrets are the mechanism.
> `secrets: inherit` forwards the *caller's* org-level secrets — not
> the called repo's secrets. This is a common misunderstanding.

### Calling a shared workflow (any application repo)

**Python repo:**
```yaml
# .github/workflows/ci.yml
name: CI

on:
  push:
    branches: [main]
  pull_request:

jobs:
  sonar:
    uses: my-org/shared-workflows/.github/workflows/sonar-python.yml@main
    secrets: inherit
    with:
      sources: src
      python-version: "3.11"
```

**Java repo (Maven):**
```yaml
jobs:
  sonar:
    uses: my-org/shared-workflows/.github/workflows/sonar-java.yml@main
    secrets: inherit
    with:
      java-version: "17"
```

**JavaScript/TypeScript repo:**
```yaml
jobs:
  sonar:
    uses: my-org/shared-workflows/.github/workflows/sonar-javascript.yml@main
    secrets: inherit
    with:
      sources: src
      node-version: "20"
```

### Auto-registration

On first run, each shared workflow calls:
```
POST /api/projects/create?project=<repo-name>&name=<repo-name>
```
A new project is created automatically. Subsequent runs skip this (`|| true`).
No Terraform changes needed when onboarding a new repository.

---

## SonarQube Configuration

### Quality Gate — "Production Gate" (set as default)

All conditions apply to **new code** (changed/added code since the new code period) unless marked *overall*.

| Metric | Operator | Threshold | Meaning |
|---|---|---|---|
| `new_violations` | GT | 0 | Zero new issues of any type |
| `new_security_hotspots_reviewed` | LT | 100% | Every hotspot must be triaged |
| `new_coverage` | LT | 80% | Minimum coverage on new code |
| `new_duplicated_lines_density` | GT | 3% | Max duplication in new code |
| `new_reliability_rating` | GT | 1 (A) | No new bugs |
| `new_security_rating` | GT | 1 (A) | No new vulnerabilities |
| `new_maintainability_rating` | GT | 1 (A) | No new code smells above A |
| `coverage` *(overall)* | LT | 60% | Floor on total project coverage |
| `duplicated_lines_density` *(overall)* | GT | 5% | Ceiling on total duplication |

> **Rating scale:** A=1, B=2, C=3, D=4. `GT 1` = "worse than A" = gate fails.
> Always use `op = "GT"` for rating metrics. Using `"LT"` causes an API error.

> **Coverage grace:** If fewer than 20 new lines exist in the change, coverage
> and duplication conditions are automatically skipped to avoid false failures
> on trivially small commits. This is SonarQube's built-in behaviour.

### New Code Period

- **Global baseline:** Last 30 days (`NUMBER_OF_DAYS`)
- **Per project (if pre-provisioned):** `PREVIOUS_VERSION` — uses `sonar.projectVersion` if set by the scanner

### Global Settings

| Setting key | Value | Purpose |
|---|---|---|
| `sonar.forceAuthentication` | `true` | All API endpoints require auth |
| `sonar.core.serverBaseURL` | `http://<EIP>:9000` | Correct links in issues, emails, PR decorations |
| `sonar.projectsDefaultVisibility` | `private` | New projects default to private |
| `sonar.web.sessionTimeoutInMinutes` | `480` | 8-hour session timeout |

---

## Quality Gate — PR Commit Size

SonarQube has **no built-in metric for lines changed per PR**. The quality gate system measures code quality dimensions (bugs, coverage, duplication) — not PR size.

For commit/PR size enforcement:

| Tool | Approach |
|---|---|
| **GitHub Actions** | `git diff --stat origin/main...HEAD \| tail -1` — fail if lines > threshold |
| **Danger.js** | First-class `lines_of_code` check, integrates with GitHub/GitLab |
| **Git pre-push hook** | `git diff HEAD~1 --shortstat` to reject locally before CI |

Community thresholds:
- < 200 lines — always fine
- 200–400 lines — acceptable with good description
- > 400 lines — flag for splitting
- > 800 lines — split before merge

---

## Makefile vs Bash — A Primer

### What is Make?

`make` was built at Bell Labs in 1976 to solve C compilation dependency tracking. Its core question: *"given these inputs, is this output stale?"* Its adoption as a task runner is a deliberate repurposing of that model.

### Anatomy of a Makefile

```makefile
# Variable
ORG := my-org

# Target: target-name: prerequisites
#         recipe (MUST be a TAB, not spaces)
deploy: init     ← "deploy" requires "init" to be up-to-date first
	./scripts/deploy.sh $(ORG)    ← recipe runs in its own shell
```

### The `.PHONY` Declaration

Without `.PHONY`, if a file named `deploy` exists in the directory, `make deploy` checks its timestamp and says "nothing to be done". `.PHONY` tells make to **always run** that target regardless of whether a file with that name exists.

```makefile
.PHONY: deploy destroy restore snapshot
```

For orchestration Makefiles (not C build systems), **every target should be in `.PHONY`**.

### Shell Pitfall: Subshell per Line

Each recipe line runs in its **own subshell**. Variables set in one line are gone on the next:

```makefile
# BROKEN — cd in line 1 doesn't affect line 2
build:
	cd /tmp
	ls           # still in original dir!

# CORRECT — chain with && or use \ continuation
build:
	cd /tmp && ls
```

### `$` vs `$$`

In Makefiles, `$` is Make's variable interpolation. To pass a literal `$` to the shell:

```makefile
show-date:
	echo "Today is $$( date )"   # $$ → $ in shell → $(date) executes
	echo "Org is $(ORG)"         # $() → Make substitution of ORG variable
```

### Why Makefile over a plain bash script?

| Feature | Makefile | Bash script |
|---|---|---|
| `make help` — auto-documented tasks | ✅ Built-in pattern | ❌ Custom implementation |
| Dependency ordering (`deploy: init`) | ✅ Declarative | ❌ Manual function calls |
| `make -n` dry-run | ✅ Free | ❌ Not built-in |
| Parallel execution (`make -j4`) | ✅ Built-in flag | ❌ Manual `&` + `wait` |
| Shared interface across projects | ✅ Universal standard | ❌ Each project varies |
| Complex logic (loops, arrays) | ❌ Limited | ✅ Full bash power |
| Shell state across steps | ❌ Subshell per line | ✅ Single session |

**This project uses the recommended hybrid pattern:**
- Makefile → thin orchestration layer (the public API)
- `scripts/*.sh` → complex logic (sourcing `ui.sh` for spinners and colours)

---

## Operational Rules

### Rule 1: Never delete `terraform_data.snapshot_before_destroy` without draining it first

If you delete the `terraform_data` block from `modules/infra/main.tf` before running `terraform destroy`, the destroy-time provisioner **will not run**. No snapshot will be taken. Data will be permanently lost.

**Safe removal procedure:**
```bash
# 1. Set count=0 on the resource, then apply (provisioner fires during destroy)
# 2. Only THEN remove the block from the .tf file
```

### Rule 2: Always use `make destroy`, never `terraform destroy` directly

`make destroy` runs `make stop` first, ensuring PostgreSQL writes a clean checkpoint. Running `terraform destroy` directly while the instance is running creates a crash-consistent (not application-consistent) snapshot.

### Rule 3: After `make restore`, verify the snapshot date

```bash
aws ec2 describe-snapshots \
  --filters "Name=tag:sonarqube-backup,Values=true" \
  --query 'sort_by(Snapshots, &StartTime)[-1].[SnapshotId,StartTime,Description]' \
  --output table
```

### Rule 4: `restore_from_snapshot` must be reset after restore

After `make restore`, if you run `terraform apply` or `make deploy` again, Terraform will still have `restore_from_snapshot=true` if you set it via var file. Use the Makefile targets which pass this flag explicitly — don't set it permanently in `terraform.tfvars`.

### Rule 5: Change default passwords before production use

Default `sonarqube_admin_password = "SonarAdmin123!"` in `variables.tf`. Override via:
```bash
# Recommended: store in a .tfvars file (gitignored)
export TF_VAR_sonarqube_admin_password="your-strong-password"
export TF_VAR_db_password="your-db-password"
```

---

## Troubleshooting

### `terraform plan` fails with SonarQube connection error

**Cause:** `installed_version` is missing or incorrect on the sonarqube provider.
**Fix:** Ensure `installed_version` is set in `main.tf` provider block. This prevents the provider from calling the SonarQube API during plan.

### Health check times out (`postcondition` fails)

**Cause:** SonarQube is taking longer than 20 minutes to start (possible on t3.medium with limited RAM).
**Debug:** SSH in and check logs:
```bash
make logs
# OR
make ssh
# then: docker compose -f /opt/sonarqube/docker-compose.yml ps
```
**Common cause:** Elasticsearch failing due to `vm.max_map_count` not being set. The user_data script sets this — check `/var/log/user_data.log` on the instance.

### `make restore` says "No snapshot found"

**Cause:** No snapshot with `Name=sonarqube-data` and `sonarqube-backup=true` tags exists in your region.
**Check:**
```bash
aws ec2 describe-snapshots \
  --filters "Name=tag:sonarqube-backup,Values=true" \
  --query 'Snapshots[*].[SnapshotId,StartTime,State]' \
  --output table
```

### `make sync-github` fails with auth error

**Cause:** `gh` CLI is not authenticated.
**Fix:** `gh auth login` or set `GH_TOKEN` environment variable.

### SonarQube shows "Cannot connect to database"

**Cause:** Data volume failed to mount at `/mnt/sonarqube`. PostgreSQL has no data directory.
**Debug:** SSH in and check:
```bash
sudo df -h /mnt/sonarqube
sudo ls -la /mnt/sonarqube/
sudo cat /var/log/user_data.log
```
