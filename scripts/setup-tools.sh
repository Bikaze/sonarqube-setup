#!/usr/bin/env bash
# =============================================================
#  setup-tools.sh — Check and install all required local tools
#
#  Target OS : Ubuntu 24.04 LTS (Noble Numbat)
#  Versions  : Fetched live from GitHub API at runtime so this
#              script never goes stale.
#
#  Tools managed:
#    ✦ Terraform (HashiCorp apt repo)
#    ✦ AWS CLI v2 (official installer)
#    ✦ GitHub CLI  (official apt repo)
#    ✦ curl  / make / openssh-client  (apt)
#
#  Usage:
#    ./scripts/setup-tools.sh          # check + install missing
#    ./scripts/setup-tools.sh --check  # check only, no installs
# =============================================================

set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHECK_ONLY=false
[[ "${1:-}" == "--check" ]] && CHECK_ONLY=true

# ── Terminal colours ─────────────────────────────────────────
BOLD='\033[1m'; DIM='\033[2m'; RESET='\033[0m'
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
CYAN='\033[0;36m'; BLUE='\033[0;34m'; MAGENTA='\033[0;35m'
IC_OK="${GREEN}✔${RESET}"; IC_FAIL="${RED}✗${RESET}"
IC_WARN="${YELLOW}⚠${RESET}"; IC_INFO="${CYAN}→${RESET}"
IC_SPIN="⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏"

# ── Logging helpers ──────────────────────────────────────────
info()    { echo -e "  ${IC_INFO}  $*"; }
ok()      { echo -e "  ${IC_OK}  $*"; }
warn()    { echo -e "  ${IC_WARN}  ${YELLOW}$*${RESET}"; }
fail()    { echo -e "  ${IC_FAIL}  ${RED}$*${RESET}"; }
dim()     { echo -e "${DIM}$*${RESET}"; }
bold()    { echo -e "${BOLD}$*${RESET}"; }

section() {
  echo ""
  echo -e "${BOLD}${CYAN}$*${RESET}"
  echo -e "${DIM}$(printf '─%.0s' $(seq 1 56))${RESET}"
}

header() {
  clear
  echo ""
  echo -e "${BOLD}${BLUE}╔══════════════════════════════════════════════════════╗${RESET}"
  echo -e "${BOLD}${BLUE}║${RESET}   ${BOLD}SonarQube Setup — Local Tools Check & Installer${RESET}   ${BOLD}${BLUE}║${RESET}"
  echo -e "${BOLD}${BLUE}╚══════════════════════════════════════════════════════╝${RESET}"
  echo ""
  if $CHECK_ONLY; then
    echo -e "  ${DIM}Mode: check only (no installs)${RESET}"
  else
    echo -e "  ${DIM}Mode: install missing tools automatically${RESET}"
  fi
  echo ""
}

# ── Spinner ──────────────────────────────────────────────────
_spin_pid=""
spin_start() {
  local msg="$1"
  (
    local i=0
    while true; do
      local c="${IC_SPIN:$((i % 10)):1}"
      printf "\r  ${CYAN}%s${RESET}  %s   " "$c" "$msg"
      sleep 0.1
      ((i++))
    done
  ) &
  _spin_pid=$!
  disown "$_spin_pid" 2>/dev/null || true
}

spin_stop() {
  local status="${1:-ok}"   # ok | fail
  [[ -n "$_spin_pid" ]] && kill "$_spin_pid" 2>/dev/null && _spin_pid=""
  printf "\r\033[K"
  if [[ "$status" == "ok" ]]; then
    ok "$2"
  else
    fail "$2"
  fi
}

run_quietly() {
  local msg="$1"; shift
  spin_start "$msg"
  if "$@" &>/tmp/setup-tools-last-cmd.log 2>&1; then
    spin_stop ok "$msg"
    return 0
  else
    spin_stop fail "$msg — see /tmp/setup-tools-last-cmd.log"
    return 1
  fi
}

# ── OS guard ─────────────────────────────────────────────────
check_os() {
  section "Operating System"
  if [[ ! -f /etc/os-release ]]; then
    warn "Cannot detect OS — proceeding anyway (script targets Ubuntu 24.04)"
    return
  fi
  # shellcheck disable=SC1091
  source /etc/os-release
  local os_name="${NAME:-unknown}"
  local os_ver="${VERSION_ID:-unknown}"
  if [[ "$ID" == "ubuntu" && "$VERSION_ID" == "24.04" ]]; then
    ok "Ubuntu 24.04 LTS detected"
  elif [[ "$ID" == "ubuntu" ]]; then
    warn "Ubuntu ${os_ver} detected (script tested on 24.04 — should still work)"
  else
    warn "${os_name} ${os_ver} detected — this script targets Ubuntu 24.04."
    warn "Installations may not work correctly on other distros."
  fi
}

# ── Fetch latest version from GitHub ─────────────────────────
# Returns the version without leading 'v'
latest_github_release() {
  local repo="$1"
  local version
  version=$(curl -sf --max-time 10 \
    "https://api.github.com/repos/${repo}/releases/latest" \
    2>/dev/null \
    | grep '"tag_name"' \
    | head -1 \
    | sed 's/.*"v*\([0-9][^"]*\)".*/\1/' \
  ) || true
  echo "${version:-unknown}"
}

# ── APT system deps ───────────────────────────────────────────
ensure_apt_prereqs() {
  section "APT prerequisites"
  info "Updating apt cache…"
  spin_start "apt-get update"
  sudo apt-get update -qq &>/tmp/setup-tools-last-cmd.log && spin_stop ok "apt cache refreshed" \
    || spin_stop fail "apt-get update failed"

  local pkgs=("curl" "wget" "unzip" "gnupg" "software-properties-common"
               "apt-transport-https" "make" "openssh-client" "jq")
  local missing=()
  for pkg in "${pkgs[@]}"; do
    dpkg -s "$pkg" &>/dev/null || missing+=("$pkg")
  done

  if [[ ${#missing[@]} -eq 0 ]]; then
    ok "All APT prerequisites already installed"
    return
  fi

  info "Installing: ${missing[*]}"
  run_quietly "Installing APT prerequisites" sudo apt-get install -y -qq "${missing[@]}"
}

# ── Version extraction helpers ───────────────────────────────
installed_terraform_version() {
  command -v terraform &>/dev/null \
    && terraform version 2>/dev/null | head -1 | sed 's/Terraform v//' \
    || echo ""
}

installed_awscli_version() {
  command -v aws &>/dev/null \
    && aws --version 2>&1 | awk '{print $1}' | sed 's/aws-cli\///' \
    || echo ""
}

installed_gh_version() {
  command -v gh &>/dev/null \
    && gh version 2>/dev/null | head -1 | awk '{print $3}' \
    || echo ""
}

# Compares two semver strings; returns 0 if $1 >= $2
version_gte() {
  # Use sort -V to compare; if the minimum version sorts first, installed is >=
  [[ "$(printf '%s\n%s' "$2" "$1" | sort -V | head -1)" == "$2" ]]
}

# ── Terraform ────────────────────────────────────────────────
check_terraform() {
  section "Terraform"
  info "Fetching latest version from GitHub…"
  local latest
  latest=$(latest_github_release "hashicorp/terraform")
  local installed
  installed=$(installed_terraform_version)

  if [[ -z "$installed" ]]; then
    warn "Not installed  (latest: ${BOLD}v${latest}${RESET})"
    TOOL_STATUS[terraform]="missing"
    TOOL_LATEST[terraform]="$latest"
    return
  fi

  if version_gte "$installed" "$latest"; then
    ok "terraform ${BOLD}v${installed}${RESET} — up to date  ${DIM}(latest: v${latest})${RESET}"
    TOOL_STATUS[terraform]="ok"
  else
    warn "terraform ${BOLD}v${installed}${RESET} installed — update available: ${BOLD}v${latest}${RESET}"
    TOOL_STATUS[terraform]="outdated"
  fi
  TOOL_LATEST[terraform]="$latest"
}

install_terraform() {
  local version="${TOOL_LATEST[terraform]}"
  info "Installing Terraform v${version} via HashiCorp apt repo…"
  spin_start "Adding HashiCorp apt key"
  sudo bash -c '
    wget -qO /usr/share/keyrings/hashicorp-archive-keyring.gpg \
      https://apt.releases.hashicorp.com/gpg
    echo "deb [arch=$(dpkg --print-architecture) \
      signed-by=/usr/share/keyrings/hashicorp-archive-keyring.gpg] \
      https://apt.releases.hashicorp.com $(lsb_release -cs) main" \
      > /etc/apt/sources.list.d/hashicorp.list
    apt-get update -qq
  ' &>/tmp/setup-tools-last-cmd.log
  spin_stop ok "HashiCorp apt repo added"

  run_quietly "Installing terraform" sudo apt-get install -y -qq terraform
  local v; v=$(installed_terraform_version)
  ok "terraform ${BOLD}v${v}${RESET} installed"
}

upgrade_terraform() {
  info "Upgrading Terraform…"
  run_quietly "Upgrading terraform" sudo apt-get install -y -qq --only-upgrade terraform
  local v; v=$(installed_terraform_version)
  ok "terraform upgraded to ${BOLD}v${v}${RESET}"
}

# ── AWS CLI ──────────────────────────────────────────────────
check_awscli() {
  section "AWS CLI"
  info "Fetching latest version from GitHub…"
  local latest
  latest=$(latest_github_release "aws/aws-cli")
  local installed
  installed=$(installed_awscli_version)

  if [[ -z "$installed" ]]; then
    warn "Not installed  (latest: ${BOLD}v${latest}${RESET})"
    TOOL_STATUS[awscli]="missing"
    TOOL_LATEST[awscli]="$latest"
    return
  fi

  if version_gte "$installed" "$latest"; then
    ok "aws-cli ${BOLD}v${installed}${RESET} — up to date  ${DIM}(latest: v${latest})${RESET}"
    TOOL_STATUS[awscli]="ok"
  else
    warn "aws-cli ${BOLD}v${installed}${RESET} installed — update available: ${BOLD}v${latest}${RESET}"
    TOOL_STATUS[awscli]="outdated"
  fi
  TOOL_LATEST[awscli]="$latest"
}

install_awscli() {
  local version="${TOOL_LATEST[awscli]}"
  local arch; arch=$(uname -m)
  # AWS uses 'aarch64' for ARM64 and 'x86_64' for AMD64
  local pkg_arch="$arch"
  info "Installing AWS CLI v${version} (arch: ${pkg_arch})…"

  local tmpdir; tmpdir=$(mktemp -d)
  trap "rm -rf ${tmpdir}" EXIT

  run_quietly "Downloading AWS CLI installer" \
    curl -fsSL --max-time 120 \
      "https://awscli.amazonaws.com/awscli-exe-linux-${pkg_arch}.zip" \
      -o "${tmpdir}/awscli.zip"

  run_quietly "Unpacking installer" \
    unzip -q "${tmpdir}/awscli.zip" -d "${tmpdir}"

  if command -v aws &>/dev/null; then
    run_quietly "Upgrading AWS CLI" \
      sudo "${tmpdir}/aws/install" --update
  else
    run_quietly "Installing AWS CLI" \
      sudo "${tmpdir}/aws/install"
  fi

  local v; v=$(installed_awscli_version)
  ok "aws-cli ${BOLD}v${v}${RESET} installed"
}

# ── GitHub CLI ───────────────────────────────────────────────
check_gh() {
  section "GitHub CLI (gh)"
  info "Fetching latest version from GitHub…"
  local latest
  latest=$(latest_github_release "cli/cli")
  local installed
  installed=$(installed_gh_version)

  if [[ -z "$installed" ]]; then
    warn "Not installed  (latest: ${BOLD}v${latest}${RESET})"
    TOOL_STATUS[gh]="missing"
    TOOL_LATEST[gh]="$latest"
    return
  fi

  if version_gte "$installed" "$latest"; then
    ok "gh ${BOLD}v${installed}${RESET} — up to date  ${DIM}(latest: v${latest})${RESET}"
    TOOL_STATUS[gh]="ok"
  else
    warn "gh ${BOLD}v${installed}${RESET} installed — update available: ${BOLD}v${latest}${RESET}"
    TOOL_STATUS[gh]="outdated"
  fi
  TOOL_LATEST[gh]="$latest"
}

install_gh() {
  info "Installing GitHub CLI via official apt repo…"
  spin_start "Adding GitHub CLI apt repo"
  sudo bash -c '
    curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
      | dd of=/usr/share/keyrings/githubcli-archive-keyring.gpg 2>/dev/null
    chmod go+r /usr/share/keyrings/githubcli-archive-keyring.gpg
    echo "deb [arch=$(dpkg --print-architecture) \
      signed-by=/usr/share/keyrings/githubcli-archive-keyring.gpg] \
      https://cli.github.com/packages stable main" \
      > /etc/apt/sources.list.d/github-cli.list
    apt-get update -qq
  ' &>/tmp/setup-tools-last-cmd.log
  spin_stop ok "GitHub CLI apt repo added"

  run_quietly "Installing gh" sudo apt-get install -y -qq gh
  local v; v=$(installed_gh_version)
  ok "gh ${BOLD}v${v}${RESET} installed"
}

upgrade_gh() {
  info "Upgrading GitHub CLI…"
  run_quietly "Upgrading gh" sudo apt-get install -y -qq --only-upgrade gh
  local v; v=$(installed_gh_version)
  ok "gh upgraded to ${BOLD}v${v}${RESET}"
}

# ── System tools (curl, make, ssh) ───────────────────────────
check_system_tools() {
  section "System tools  (curl · make · ssh)"
  local all_ok=true

  for tool in curl make ssh; do
    if command -v "$tool" &>/dev/null; then
      local v
      case "$tool" in
        curl) v=$(curl --version 2>&1 | head -1 | awk '{print $2}') ;;
        make) v=$(make --version 2>&1 | head -1 | grep -oP '[\d.]+' | head -1) ;;
        ssh)  v=$(ssh -V 2>&1 | awk '{print $1}') ;;
      esac
      ok "${tool}  ${DIM}${v}${RESET}"
    else
      warn "${tool} — not found"
      TOOL_STATUS[$tool]="missing"
      all_ok=false
    fi
  done
  $all_ok && TOOL_STATUS[system]="ok" || TOOL_STATUS[system]="missing"
}

install_system_tools() {
  local pkgs=()
  command -v curl &>/dev/null || pkgs+=("curl")
  command -v make &>/dev/null || pkgs+=("make")
  command -v ssh  &>/dev/null || pkgs+=("openssh-client")
  [[ ${#pkgs[@]} -eq 0 ]] && return
  run_quietly "Installing ${pkgs[*]}" sudo apt-get install -y -qq "${pkgs[@]}"
}

# ── SSH key check ─────────────────────────────────────────────
check_ssh_key() {
  section "SSH key  (~/.ssh/id_ed25519)"
  local key="$HOME/.ssh/id_ed25519"
  if [[ -f "$key" ]]; then
    local perms; perms=$(stat -c "%a" "$key")
    ok "Key file exists"
    if [[ "$perms" == "600" || "$perms" == "400" ]]; then
      ok "Permissions: ${perms}  ${DIM}(correct)${RESET}"
    else
      warn "Permissions: ${perms} — should be 600"
      warn "Fix with:  chmod 600 ~/.ssh/id_ed25519"
    fi
  else
    warn "~/.ssh/id_ed25519 not found"
    info "This key is used by 'make ssh' and 'make logs'."
    info "Copy your private key there or generate one:"
    dim "    ssh-keygen -t ed25519 -f ~/.ssh/id_ed25519"
  fi
}

# ── Credential checks ─────────────────────────────────────────
check_credentials() {
  section "Credentials"

  # AWS
  info "Checking AWS credentials…"
  if command -v aws &>/dev/null && aws sts get-caller-identity &>/dev/null 2>&1; then
    local acct; acct=$(aws sts get-caller-identity --query Account --output text 2>/dev/null)
    local user; user=$(aws sts get-caller-identity --query Arn --output text 2>/dev/null | awk -F/ '{print $NF}')
    ok "AWS credentials valid  ${DIM}(account: ${acct}, user: ${user})${RESET}"
  elif ! command -v aws &>/dev/null; then
    dim "    (skipped — aws not installed)"
  else
    warn "AWS credentials not configured"
    info "Run:  aws configure"
    info "  OR  export AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY"
  fi

  # GitHub
  info "Checking GitHub CLI auth…"
  if command -v gh &>/dev/null && gh auth status &>/dev/null 2>&1; then
    local gh_user; gh_user=$(gh api user --jq .login 2>/dev/null || echo "unknown")
    ok "GitHub CLI authenticated  ${DIM}(user: ${gh_user})${RESET}"
  elif ! command -v gh &>/dev/null; then
    dim "    (skipped — gh not installed)"
  else
    warn "GitHub CLI not authenticated"
    info "Run:  gh auth login"
    info "  OR  export GH_TOKEN=<your-pat>"
    info "Required scopes: admin:org  (for setting org secrets/variables)"
  fi
}

# ── Decision: install or upgrade ─────────────────────────────
maybe_act() {
  local tool="$1"
  local install_fn="$2"
  local upgrade_fn="${3:-$install_fn}"

  local status="${TOOL_STATUS[$tool]:-ok}"
  if $CHECK_ONLY; then
    return
  fi

  case "$status" in
    missing)
      $install_fn
      RESULTS_INSTALLED+=("$tool")
      ;;
    outdated)
      echo -e "\n  ${IC_WARN}  ${YELLOW}Upgrade ${tool}? [y/N]${RESET} " && read -r answer
      if [[ "${answer,,}" == "y" ]]; then
        $upgrade_fn
        RESULTS_UPGRADED+=("$tool")
      else
        info "Skipping upgrade of ${tool}"
        RESULTS_SKIPPED+=("$tool")
      fi
      ;;
    ok)
      # nothing to do
      ;;
  esac
}

# ── Summary ───────────────────────────────────────────────────
print_summary() {
  section "Summary"

  local all_good=true

  for tool in terraform awscli gh system; do
    local status="${TOOL_STATUS[$tool]:-ok}"
    case "$status" in
      ok)       ok "  ${BOLD}${tool}${RESET}  — ready" ;;
      missing)  fail "  ${BOLD}${tool}${RESET}  — not installed";    all_good=false ;;
      outdated) warn "  ${BOLD}${tool}${RESET}  — outdated (upgrade available)" ;;
    esac
  done

  echo ""

  if [[ ${#RESULTS_INSTALLED[@]} -gt 0 ]]; then
    ok "${GREEN}Installed:${RESET}  ${RESULTS_INSTALLED[*]}"
  fi
  if [[ ${#RESULTS_UPGRADED[@]} -gt 0 ]]; then
    ok "${GREEN}Upgraded:${RESET}   ${RESULTS_UPGRADED[*]}"
  fi
  if [[ ${#RESULTS_SKIPPED[@]} -gt 0 ]]; then
    warn "Skipped:    ${RESULTS_SKIPPED[*]}"
  fi

  echo ""
  if $all_good || ! $CHECK_ONLY; then
    ok "${GREEN}${BOLD}All required tools are present.${RESET}"
    echo ""
    info "Next step:"
    dim "    cd sonarqube-setup && make deploy ORG=<your-github-org>"
  else
    warn "Some tools are missing. Run without ${BOLD}--check${RESET} to install them."
  fi
  echo ""
}

# ── Main ──────────────────────────────────────────────────────
declare -A TOOL_STATUS=()
declare -A TOOL_LATEST=()
RESULTS_INSTALLED=()
RESULTS_UPGRADED=()
RESULTS_SKIPPED=()

header

# Require sudo early so the user gets prompted once upfront,
# not buried in the middle of the output.
if ! $CHECK_ONLY; then
  if [[ $EUID -ne 0 ]]; then
    echo -e "  ${IC_WARN}  ${YELLOW}This script will install packages with sudo.${RESET}"
    echo -e "  ${DIM}You may be prompted for your password.${RESET}\n"
    sudo -v  # cache credentials
    # Keep sudo alive for the duration of the script
    ( while true; do sudo -n true; sleep 50; done ) &
    _SUDO_KEEPALIVE_PID=$!
    trap "kill ${_SUDO_KEEPALIVE_PID} 2>/dev/null || true" EXIT
  fi
  ensure_apt_prereqs
fi

check_os
check_terraform            ; maybe_act terraform  install_terraform  upgrade_terraform
check_awscli               ; maybe_act awscli     install_awscli     install_awscli
check_gh                   ; maybe_act gh         install_gh         upgrade_gh
check_system_tools         ; maybe_act system     install_system_tools

check_ssh_key
check_credentials
print_summary
