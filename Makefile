# =============================================================
#   SonarQube on AWS — Makefile
#   Single entrypoint for all infrastructure operations.
#
#   Usage:   make <target> [ORG=<github-org>]
#   Example: make deploy ORG=my-github-org
#
#   Makefile primer:
#   - Each target is a task name. Targets list prerequisites
#     after the colon: deploy: init plan
#   - Recipe lines (commands) MUST be indented with a TAB.
#   - .PHONY prevents clashes with files of the same name.
#   - $$ in recipes = literal $ passed to the shell.
#   - @  prefix suppresses command echoing.
# =============================================================

# ─────────────────────────────────────────────────────────────
# CONFIGURATION
# ─────────────────────────────────────────────────────────────

ORG    ?= $(error ORG is required. Usage: make <target> ORG=<github-org>)
SHELL  := /usr/bin/env bash
.DEFAULT_GOAL := help

# Ensure scripts are executable on first use
SCRIPTS := scripts/ui.sh scripts/deploy.sh scripts/destroy.sh \
           scripts/restore.sh scripts/snapshot.sh scripts/stop.sh \
           scripts/start.sh scripts/post-apply.sh scripts/setup-tools.sh

# ─────────────────────────────────────────────────────────────
# PHONY TARGETS
# Declaring all non-file targets as phony prevents make from
# treating them as filenames and skipping them if a file of
# the same name exists in the directory.
# ─────────────────────────────────────────────────────────────

.PHONY: help setup setup-check init plan deploy stop start destroy restore \
        snapshot sync-github output ssh logs chmod-scripts

# ─────────────────────────────────────────────────────────────
# SETUP — check and install local dependencies
# ─────────────────────────────────────────────────────────────

setup: chmod-scripts ## Check local dependencies and install any that are missing (Ubuntu 24.04)
	@./scripts/setup-tools.sh

setup-check: chmod-scripts ## Check local dependencies without installing anything
	@./scripts/setup-tools.sh --check

# ─────────────────────────────────────────────────────────────
# HELP — auto-generated from ## comments
# ─────────────────────────────────────────────────────────────

help: ## Show this help message
	@echo ""
	@echo "  ╔══════════════════════════════════════════════════════╗"
	@echo "  ║          SonarQube on AWS — Command Reference        ║"
	@echo "  ╚══════════════════════════════════════════════════════╝"
	@echo ""
	@echo "  Usage:  make <target> [ORG=<github-org>]"
	@echo ""
	@echo "  ── Infrastructure ─────────────────────────────────────"
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) \
		| awk 'BEGIN {FS = ":.*?## "}; /─/ {print ""; next}; {printf "  \033[36m%-18s\033[0m %s\n", $$1, $$2}'
	@echo ""
	@echo "  ── Examples ───────────────────────────────────────────"
	@echo "  make deploy ORG=my-org          # Full first-time deploy"
	@echo "  make stop                        # Stop instance (save costs)"
	@echo "  make start ORG=my-org           # Restart instance"
	@echo "  make destroy ORG=my-org         # Snapshot + full teardown"
	@echo "  make restore ORG=my-org         # Rebuild from latest snapshot"
	@echo "  make snapshot                    # Ad-hoc backup (no destroy)"
	@echo ""

# ─────────────────────────────────────────────────────────────
# SETUP
# ─────────────────────────────────────────────────────────────

chmod-scripts: ## Make all scripts executable
	@chmod +x $(SCRIPTS)
	@echo "   ✔  Scripts are executable."

init: chmod-scripts ## Initialise Terraform providers and modules
	@echo ""
	@echo "  ╔══════════════════════════════════════════════════════╗"
	@echo "  ║                  Terraform Init                      ║"
	@echo "  ╚══════════════════════════════════════════════════════╝"
	@echo ""
	@terraform init -upgrade

# ─────────────────────────────────────────────────────────────
# PLAN
# ─────────────────────────────────────────────────────────────

plan: chmod-scripts ## Preview infrastructure changes without applying
	@echo ""
	@echo "  ╔══════════════════════════════════════════════════════╗"
	@echo "  ║                  Terraform Plan                      ║"
	@echo "  ╚══════════════════════════════════════════════════════╝"
	@echo ""
	@terraform plan -input=false

# ─────────────────────────────────────────────────────────────
# DEPLOY — provision infrastructure + configure SonarQube + sync GitHub
# ─────────────────────────────────────────────────────────────

deploy: chmod-scripts ## [ORG=] Deploy infra, configure SonarQube, set GitHub org secret/variable
	@./scripts/deploy.sh "$(ORG)"

# ─────────────────────────────────────────────────────────────
# LIFECYCLE — stop / start
# ─────────────────────────────────────────────────────────────

stop: chmod-scripts ## Stop the EC2 instance (saves compute costs, EBS/EIP still billed)
	@./scripts/stop.sh

start: chmod-scripts ## [ORG=] Start a stopped EC2 instance and re-sync GitHub
	@./scripts/start.sh "$(ORG)"

# ─────────────────────────────────────────────────────────────
# DESTROY — stop instance, snapshot data volume, terraform destroy
# ─────────────────────────────────────────────────────────────

destroy: chmod-scripts ## [ORG=] Stop instance → snapshot data volume → destroy all AWS infra
	@./scripts/destroy.sh "$(ORG)"

# ─────────────────────────────────────────────────────────────
# RESTORE — recreate infra from the latest snapshot
# ─────────────────────────────────────────────────────────────

restore: chmod-scripts ## [ORG=] Rebuild infra from latest sonarqube-data EBS snapshot
	@./scripts/restore.sh "$(ORG)"

# ─────────────────────────────────────────────────────────────
# SNAPSHOT — ad-hoc backup without destroying anything
# ─────────────────────────────────────────────────────────────

snapshot: chmod-scripts ## Take an ad-hoc EBS snapshot: stop → snapshot → restart (no destroy)
	@./scripts/snapshot.sh

# ─────────────────────────────────────────────────────────────
# GITHUB SYNC — re-push outputs to GitHub org
# ─────────────────────────────────────────────────────────────

sync-github: chmod-scripts ## [ORG=] Re-sync SONAR_TOKEN + SONAR_HOST_URL to GitHub org (use after IP changes)
	@./scripts/post-apply.sh "$(ORG)"

# ─────────────────────────────────────────────────────────────
# UTILITIES
# ─────────────────────────────────────────────────────────────

output: ## Show all Terraform outputs
	@echo ""
	@terraform output
	@echo ""

ssh: ## SSH into the SonarQube server
	@SSH_CMD=$$(terraform output -raw ssh_command 2>/dev/null) && \
	echo "  Connecting: $$SSH_CMD" && \
	eval "$$SSH_CMD"

logs: ## Tail SonarQube Docker Compose logs via SSH
	@IP=$$(terraform output -raw public_ip 2>/dev/null) && \
	echo "  Connecting to $$IP and tailing logs..." && \
	ssh -i ~/.ssh/id_ed25519 -o StrictHostKeyChecking=no \
	  ec2-user@"$$IP" \
	  "docker compose -f /opt/sonarqube/docker-compose.yml logs -f --tail=100"
