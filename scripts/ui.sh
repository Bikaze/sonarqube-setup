#!/usr/bin/env bash
# =============================================================
# ui.sh — Terminal presentation helpers for SonarQube Makefile
# Source this file in other scripts: source "$(dirname "$0")/ui.sh"
# =============================================================

# ─────────────────────────────────────────────────────────────
# COLOURS & STYLES
# ─────────────────────────────────────────────────────────────

RESET='\033[0m'
BOLD='\033[1m'
DIM='\033[2m'

BLACK='\033[0;30m'
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
MAGENTA='\033[0;35m'
CYAN='\033[0;36m'
WHITE='\033[0;37m'

# ─────────────────────────────────────────────────────────────
# PRINT HELPERS
# ─────────────────────────────────────────────────────────────

print_header() {
  echo ""
  echo -e "${BOLD}${BLUE}╔══════════════════════════════════════════════════════╗${RESET}"
  printf "${BOLD}${BLUE}║  %-52s  ║${RESET}\n" "$1"
  echo -e "${BOLD}${BLUE}╚══════════════════════════════════════════════════════╝${RESET}"
  echo ""
}

print_section() {
  echo ""
  echo -e "${BOLD}${CYAN}▶  $1${RESET}"
  echo -e "${DIM}   ──────────────────────────────────────────────${RESET}"
}

print_info() {
  echo -e "   ${BLUE}ℹ${RESET}  $1"
}

print_success() {
  echo -e "   ${GREEN}✔${RESET}  $1"
}

print_warning() {
  echo -e "   ${YELLOW}⚠${RESET}  $1"
}

print_error() {
  echo -e "   ${RED}✖${RESET}  $1" >&2
}

print_done() {
  echo ""
  echo -e "   ${BOLD}${GREEN}✔  Done:${RESET}  $1"
  echo ""
}

print_summary() {
  echo ""
  echo -e "${BOLD}${GREEN}┌──────────────────────────────────────────────────────┐${RESET}"
  printf "${BOLD}${GREEN}│  %-52s  │${RESET}\n" "$1"
  echo -e "${BOLD}${GREEN}└──────────────────────────────────────────────────────┘${RESET}"
  echo ""
}

# ─────────────────────────────────────────────────────────────
# FAIL — print error and exit
# ─────────────────────────────────────────────────────────────

fail() {
  print_error "$1"
  echo ""
  exit 1
}

# ─────────────────────────────────────────────────────────────
# SPINNER
#
# Usage:
#   some_long_command &
#   spin $! "Doing something..."
#   wait   ← capture final exit code if needed
#
# The spinner renders a braille animation next to the message.
# On completion it prints a ✔ or ✖ with the elapsed time.
# ─────────────────────────────────────────────────────────────

spin() {
  local pid="$1"
  local message="$2"
  local frames=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')
  local i=0
  local start_time=$SECONDS

  # Hide cursor
  tput civis 2>/dev/null || true

  while kill -0 "$pid" 2>/dev/null; do
    local elapsed=$(( SECONDS - start_time ))
    printf "\r   ${CYAN}%s${RESET}  %s  ${DIM}(%ds)${RESET}   " \
      "${frames[$((i % 10))]}" "$message" "$elapsed"
    i=$(( i + 1 ))
    sleep 0.1
  done

  # Wait for the process and capture its exit code
  wait "$pid"
  local exit_code=$?
  local elapsed=$(( SECONDS - start_time ))

  # Clear the spinner line
  printf "\r%*s\r" "$(tput cols 2>/dev/null || echo 80)" ""

  # Restore cursor
  tput cnorm 2>/dev/null || true

  if [[ $exit_code -eq 0 ]]; then
    printf "   ${GREEN}✔${RESET}  %s  ${DIM}(%ds)${RESET}\n" "$message" "$elapsed"
  else
    printf "   ${RED}✖${RESET}  %s  ${DIM}(%ds)${RESET}\n" "$message" "$elapsed"
  fi

  return $exit_code
}

# ─────────────────────────────────────────────────────────────
# RUN_STEP
#
# Runs a command with a spinner. Output is suppressed during
# the spinner and shown only on failure.
#
# Usage: run_step "Deploying infrastructure" terraform apply -auto-approve
# ─────────────────────────────────────────────────────────────

run_step() {
  local message="$1"
  shift

  local log_file
  log_file=$(mktemp /tmp/sonar_step.XXXXXX)

  "$@" >"$log_file" 2>&1 &
  local pid=$!

  spin "$pid" "$message"
  local exit_code=$?

  if [[ $exit_code -ne 0 ]]; then
    echo ""
    print_error "Command failed. Output:"
    echo -e "${DIM}─────────────────────────────────────────────────${RESET}"
    cat "$log_file"
    echo -e "${DIM}─────────────────────────────────────────────────${RESET}"
  fi

  rm -f "$log_file"
  return $exit_code
}

# ─────────────────────────────────────────────────────────────
# REQUIRE_TOOL — fail fast if a CLI is not installed
# ─────────────────────────────────────────────────────────────

require_tool() {
  local tool="$1"
  local hint="${2:-Install $tool before continuing.}"
  if ! command -v "$tool" &>/dev/null; then
    fail "$tool is not installed or not in PATH. $hint"
  fi
}

# ─────────────────────────────────────────────────────────────
# REQUIRE_TF_OUTPUT — fail if terraform has not been applied
# ─────────────────────────────────────────────────────────────

require_tf_output() {
  local output_name="$1"
  local value
  value=$(terraform output -raw "$output_name" 2>/dev/null)
  if [[ -z "$value" ]]; then
    fail "terraform output '$output_name' is empty. Run 'make deploy' first."
  fi
  echo "$value"
}

# ─────────────────────────────────────────────────────────────
# REQUIRE_GH_AUTH — fail if gh CLI is not authenticated
# ─────────────────────────────────────────────────────────────

require_gh_auth() {
  require_tool "gh" "Install GitHub CLI: https://cli.github.com"
  if ! gh auth status &>/dev/null; then
    fail "gh CLI is not authenticated. Run: gh auth login  OR  set GH_TOKEN env var."
  fi
}

# ─────────────────────────────────────────────────────────────
# REQUIRE_AWS_AUTH — fail if aws CLI has no credentials
# ─────────────────────────────────────────────────────────────

require_aws_auth() {
  require_tool "aws" "Install AWS CLI v2: https://docs.aws.amazon.com/cli/latest/userguide/install-cliv2.html"
  if ! aws sts get-caller-identity &>/dev/null; then
    fail "AWS CLI has no valid credentials. Configure with 'aws configure' or set env vars."
  fi
}
