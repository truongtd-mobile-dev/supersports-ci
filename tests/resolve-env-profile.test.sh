#!/usr/bin/env bash
# Plain-bash tests for .github/scripts/resolve-env-profile.sh (no framework).
# Run from anywhere: bash tests/resolve-env-profile.test.sh

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/.github/scripts/resolve-env-profile.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

FAILED=0

# run_case <name> <ENVIRONMENT> <ENV_PROFILE> <LOYALTY_RESOURCE_ID>
# Sets: CASE_EXIT, CASE_STDOUT, CASE_OUTPUT_FILE (contents of $GITHUB_OUTPUT).
run_case() {
  local name="$1" environment="$2" profile="$3" loyalty_id="$4"
  local out_file="$WORK/$name.output"
  : > "$out_file"
  CASE_STDOUT="$(
    ENVIRONMENT="$environment" \
      ENV_PROFILE="$profile" \
      LOYALTY_RESOURCE_ID="$loyalty_id" \
      GITHUB_OUTPUT="$out_file" \
      bash "$SCRIPT" 2>&1
  )"
  CASE_EXIT=$?
  CASE_OUTPUT_FILE="$(cat "$out_file")"
}

pass() { echo "PASS $1"; }
fail() {
  echo "FAIL $1: $2"
  FAILED=1
}

expect_exit() { # <name> <expected>
  [ "$CASE_EXIT" -eq "$2" ] || { fail "$1" "exit was $CASE_EXIT, expected $2"; return 1; }
}
expect_output_file() { # <name> <expected exact contents>
  [ "$CASE_OUTPUT_FILE" = "$2" ] || { fail "$1" "GITHUB_OUTPUT was '$CASE_OUTPUT_FILE', expected '$2'"; return 1; }
}
expect_stdout_has() { # <name> <substring>
  case "$CASE_STDOUT" in
    *"$2"*) return 0 ;;
    *) fail "$1" "stdout missing '$2' (got: $CASE_STDOUT)"; return 1 ;;
  esac
}

run_case default_staging staging default ""
expect_exit default_staging 0 && expect_output_file default_staging "override=" && pass default_staging

run_case default_live live default ""
expect_exit default_live 0 && expect_output_file default_live "override=" && pass default_live

run_case empty_profile_treated_as_default live "" ""
expect_exit empty_profile_treated_as_default 0 \
  && expect_output_file empty_profile_treated_as_default "override=" \
  && pass empty_profile_treated_as_default

run_case loyalty_staging_ok staging loyalty "abc-123"
expect_exit loyalty_staging_ok 0 \
  && expect_output_file loyalty_staging_ok "override=abc-123" \
  && pass loyalty_staging_ok

run_case loyalty_live_rejected live loyalty "abc-123"
expect_exit loyalty_live_rejected 1 \
  && expect_stdout_has loyalty_live_rejected "::error::" \
  && expect_stdout_has loyalty_live_rejected "loyalty" \
  && expect_stdout_has loyalty_live_rejected "live" \
  && pass loyalty_live_rejected

run_case loyalty_missing_secret staging loyalty ""
expect_exit loyalty_missing_secret 1 \
  && expect_stdout_has loyalty_missing_secret "PASSBOLT_RESOURCE_ID_LOYALTY" \
  && expect_output_file loyalty_missing_secret "" \
  && pass loyalty_missing_secret

run_case unknown_profile staging foo "abc-123"
expect_exit unknown_profile 1 \
  && expect_stdout_has unknown_profile "default" \
  && expect_stdout_has unknown_profile "loyalty" \
  && pass unknown_profile

exit "$FAILED"
