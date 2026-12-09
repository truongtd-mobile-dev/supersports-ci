#!/usr/bin/env bash
# Validate an (environment, env profile) pair and map the profile to the
# Passbolt resource id that should replace the staging one.
#
# Inputs (env vars): ENVIRONMENT, ENV_PROFILE, LOYALTY_RESOURCE_ID, GITHUB_OUTPUT
# Output: one line `override=<resource id>` in $GITHUB_OUTPUT (empty for the
# default profile). Any invalid combination prints an ::error:: line and exits 1.
#
# To add a profile: add a branch to the case below, a matching input on the
# check-env-profile action, an option in the orchestrator workflows, a secret,
# and a case in tests/resolve-env-profile.test.sh.

set -euo pipefail

ENVIRONMENT="${ENVIRONMENT:-}"
ENV_PROFILE="${ENV_PROFILE:-default}"
LOYALTY_RESOURCE_ID="${LOYALTY_RESOURCE_ID:-}"

case "$ENV_PROFILE" in
  default)
    echo "override=" >> "$GITHUB_OUTPUT"
    exit 0
    ;;
  loyalty) ;;
  *)
    echo "::error::Unknown env_profile '$ENV_PROFILE'. Allowed values: default, loyalty."
    exit 1
    ;;
esac

if [ "$ENVIRONMENT" != "staging" ]; then
  echo "::error::env_profile '$ENV_PROFILE' is staging-only, but environment is '$ENVIRONMENT'. Use environment=staging or env_profile=default."
  exit 1
fi

case "$ENV_PROFILE" in
  loyalty)
    if [ -z "$LOYALTY_RESOURCE_ID" ]; then
      echo "::error::env_profile=loyalty needs the repository secret PASSBOLT_RESOURCE_ID_LOYALTY, but it is empty or not set."
      exit 1
    fi
    echo "override=$LOYALTY_RESOURCE_ID" >> "$GITHUB_OUTPUT"
    ;;
esac
