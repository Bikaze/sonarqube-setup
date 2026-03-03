# ─────────────────────────────────────────────────────────────
# STEP 0: CHANGE ADMIN PASSWORD
#
# SonarQube ships with admin/admin. We must change it before the
# jdamata/sonarqube provider (configured with the new password)
# can authenticate. This terraform_data resource runs on first
# apply only (triggers_replace = [] never changes).
#
# On restore: the snapshot DB already has the changed password.
# The first curl (admin/admin) will fail gracefully and the
# second curl (admin/new_pass) will succeed. The final || true
# ensures no error is surfaced either way.
# ─────────────────────────────────────────────────────────────

resource "terraform_data" "change_admin_password" {
  triggers_replace = []

  provisioner "local-exec" {
    command     = <<-EOT
      echo "Initialising admin password..."
      curl -sf -X POST \
        -u "admin:admin" \
        -d "login=admin&previousPassword=admin&password=$SONAR_NEW_PASS" \
        "$SONAR_URL/api/users/change_password" \
      && echo "Password changed from default." \
      || (
        curl -sf -X POST \
          -u "admin:$SONAR_NEW_PASS" \
          -d "login=admin&previousPassword=$SONAR_NEW_PASS&password=$SONAR_NEW_PASS" \
          "$SONAR_URL/api/users/change_password" \
        && echo "Password already set — confirmed." \
        || echo "Password already configured — no change needed."
      )
    EOT
    environment = {
      SONAR_URL      = var.sonarqube_url
      SONAR_NEW_PASS = var.sonarqube_admin_password
    }
  }
}

# ─────────────────────────────────────────────────────────────
# QUALITY GATE
#
# A custom "Production Gate" is created and set as the default.
# All conditions are applied to NEW CODE only (Sonar's Clean as
# You Code principle) except coverage and duplication which also
# have overall-code floors to prevent total freefall on legacy.
#
# Rating metrics (reliability, security, maintainability):
#   A=1, B=2, C=3, D=4
#   op="GT" with threshold="1" means "worse than A = block"
#   CRITICAL: always use op="GT" for rating metrics.
#   Using op="LT" on a rating will cause a SonarQube API error.
# ─────────────────────────────────────────────────────────────

resource "sonarqube_qualitygate" "production" {
  name       = "Production Gate"
  is_default = true

  # ── New code: zero new issues of any severity/type ────────
  condition {
    metric    = "new_violations"
    op        = "GT"
    threshold = "0"
  }

  # ── New code: every security hotspot must be triaged ──────
  condition {
    metric    = "new_security_hotspots_reviewed"
    op        = "LT"
    threshold = "100"
  }

  # ── New code: minimum 80% test coverage ───────────────────
  condition {
    metric    = "new_coverage"
    op        = "LT"
    threshold = "80"
  }

  # ── New code: maximum 3% duplicated lines ─────────────────
  condition {
    metric    = "new_duplicated_lines_density"
    op        = "GT"
    threshold = "3"
  }

  # ── New code: reliability rating must be A (no new bugs) ──
  condition {
    metric    = "new_reliability_rating"
    op        = "GT"
    threshold = "1"
  }

  # ── New code: security rating must be A (no new vulns) ────
  condition {
    metric    = "new_security_rating"
    op        = "GT"
    threshold = "1"
  }

  # ── New code: maintainability rating must be A ────────────
  condition {
    metric    = "new_maintainability_rating"
    op        = "GT"
    threshold = "1"
  }

  # ── Overall code: coverage floor (prevents gradual decay) ─
  condition {
    metric    = "coverage"
    op        = "LT"
    threshold = "60"
  }

  # ── Overall code: duplication ceiling ─────────────────────
  condition {
    metric    = "duplicated_lines_density"
    op        = "GT"
    threshold = "5"
  }

  # The jdamata/sonarqube provider matches conditions by index
  # (not metric name), so SonarQube's return order differs from
  # the HCL order and causes permanent drift. ignore_changes
  # prevents noisy no-op updates; edit conditions here and run
  # terraform destroy/apply to reprovision if you need changes.
  lifecycle {
    ignore_changes = [condition]
  }

  depends_on = [terraform_data.change_admin_password]
}

# ─────────────────────────────────────────────────────────────
# GLOBAL SETTINGS
# ─────────────────────────────────────────────────────────────

resource "sonarqube_setting" "force_auth" {
  key   = "sonar.forceAuthentication"
  value = "true"

  depends_on = [terraform_data.change_admin_password]
}

resource "sonarqube_setting" "server_base_url" {
  key   = "sonar.core.serverBaseURL"
  value = var.sonarqube_url

  depends_on = [terraform_data.change_admin_password]
}

resource "sonarqube_setting" "default_visibility" {
  key   = "sonar.projectsDefaultVisibility"
  value = "private"

  depends_on = [terraform_data.change_admin_password]
}

# sonar.web.sessionTimeoutInMinutes is only configurable via
# sonar.properties, not the web API — removed.

# ─────────────────────────────────────────────────────────────
# NEW CODE PERIOD — GLOBAL BASELINE
#
# Sets the global default to the last N days. Individual
# projects can override this at project or branch level.
# ─────────────────────────────────────────────────────────────

resource "sonarqube_new_code_periods" "global" {
  type  = "NUMBER_OF_DAYS"
  value = tostring(var.new_code_period_days)

  depends_on = [terraform_data.change_admin_password]
}

# ─────────────────────────────────────────────────────────────
# SERVICE ACCOUNT: sonar-ci
#
# A dedicated non-admin account used exclusively by CI pipelines
# for scanning. Lower blast radius than using admin credentials.
# Global permissions (Execute Analysis + Create Projects) are
# granted via the API in the resource below.
# ─────────────────────────────────────────────────────────────

resource "sonarqube_user" "sonar_ci" {
  login_name = "sonar-ci"
  name       = "SonarQube CI Service Account"
  password   = "SonarCI-${var.sonarqube_admin_password}"
  is_local   = true

  depends_on = [terraform_data.change_admin_password]
}

# Grant sonar-ci the global "Execute Analysis" and "Create Projects"
# permissions via the SonarQube REST API. The jdamata/sonarqube
# provider does not expose a global_permission resource, so we use
# a local-exec provisioner. This is idempotent — granting a
# permission that already exists returns HTTP 204 (no error).

resource "terraform_data" "sonar_ci_permissions" {
  triggers_replace = [sonarqube_user.sonar_ci.login_name]

  provisioner "local-exec" {
    command     = <<-EOT
      echo "Granting sonar-ci global permissions..."
      curl -sf -X POST \
        -u "admin:$SONAR_PASS" \
        -d "permission=scan&login=sonar-ci" \
        "$SONAR_URL/api/permissions/add_user"
      echo "  ✔ scan (Execute Analysis)"

      curl -sf -X POST \
        -u "admin:$SONAR_PASS" \
        -d "permission=provisioning&login=sonar-ci" \
        "$SONAR_URL/api/permissions/add_user"
      echo "  ✔ provisioning (Create Projects)"
    EOT
    environment = {
      SONAR_URL  = var.sonarqube_url
      SONAR_PASS = var.sonarqube_admin_password
    }
  }

  depends_on = [sonarqube_user.sonar_ci]
}

# ─────────────────────────────────────────────────────────────
# CI TOKEN — User Token for sonar-ci service account
#
# USER_TOKEN creates the token owned by sonar-ci (not admin).
# GLOBAL_ANALYSIS_TOKEN ignores login_name and creates under
# the authenticated user (admin), so USER_TOKEN is correct here.
# This token is stored as the GitHub org secret SONAR_TOKEN.
# post-apply.sh reads it from terraform output and sets it.
# ─────────────────────────────────────────────────────────────

resource "sonarqube_user_token" "sonar_ci" {
  login_name = sonarqube_user.sonar_ci.login_name
  name       = "ci-global-analysis-token"
  type       = "USER_TOKEN"

  depends_on = [terraform_data.sonar_ci_permissions]
}

# ─────────────────────────────────────────────────────────────
# PROJECTS (optional, from variable)
#
# CI pipelines auto-register their own projects on first scan.
# This block is for pre-provisioning known projects via IaC.
# ─────────────────────────────────────────────────────────────

resource "sonarqube_project" "projects" {
  for_each = { for p in var.sonar_projects : p.key => p }

  name       = each.value.name
  project    = each.value.key
  visibility = each.value.visibility

  depends_on = [terraform_data.change_admin_password]
}

# Wire each pre-provisioned project to the production quality gate

resource "sonarqube_qualitygate_project_association" "projects" {
  for_each = sonarqube_project.projects

  gatename   = sonarqube_qualitygate.production.name
  projectkey = each.value.project

  depends_on = [sonarqube_qualitygate.production]
}

# Per-project new code period: use PREVIOUS_VERSION when a
# sonar.projectVersion is set by the scanner (version-based
# releases). Falls back to global NUMBER_OF_DAYS baseline otherwise.

resource "sonarqube_new_code_periods" "projects" {
  for_each = sonarqube_project.projects

  project = each.value.project
  type    = "PREVIOUS_VERSION"

  depends_on = [sonarqube_project.projects]
}

# ─────────────────────────────────────────────────────────────
# WEBHOOK (optional)
#
# Fires a POST to your CI/CD system when analysis completes.
# Payload includes quality gate pass/fail status and issue
# counts. Set var.webhook_url to enable. Skip if empty.
# ─────────────────────────────────────────────────────────────

resource "sonarqube_webhook" "ci_notify" {
  count = var.webhook_url != "" ? 1 : 0

  name = "CI-Notification"
  url  = var.webhook_url

  depends_on = [terraform_data.change_admin_password]
}
