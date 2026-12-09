# env_profile Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let `internal-testing.yml` and `maestro.yml` build the staging app with a different env (profile `loyalty`) fetched from its own Passbolt resource, without touching the app repo.

**Architecture:** A new composite action `check-env-profile` validates the (environment, profile) pair and maps the profile to a Passbolt resource id. `setup-env` takes that id as an optional override, so the fetched content still lands in `.env.stg`. The three reusable workflows call the check first, then pass the override on; the two orchestrators expose the new inputs.

**Tech Stack:** GitHub Actions (composite actions, `workflow_call`), bash, actionlint 1.7.12 (installed at `/opt/homebrew/bin/actionlint`).

**Spec:** `docs/superpowers/specs/2026-12-09-env-profile-design.md`

**Repo:** `/Volumes/flash/www/supersports-ci-sandbox` (CI repo, branch `main`). All paths below are relative to it.

## Global Constraints

- Do not touch the app repo (`app.config.js`, `scripts/passbolt-env.ts`, Fastfile).
- Do not commit or push. Leave everything as working-tree changes for Aiden to review.
- Comments and messages inside workflow/script files are written in English.
- Profile values are exactly `default` and `loyalty`. `default` must reproduce today's behavior byte for byte.
- A profile other than `default` is only valid with `environment: staging`.
- The secret is named exactly `PASSBOLT_RESOURCE_ID_LOYALTY`. Never fall back to the staging resource when it is missing.
- `maestro.yml` keeps `live` as the default `environment`.
- `testflight.yml` and `aab.yml` are not modified; they get `default` through the `workflow_call` default.
- Baseline: `actionlint` exits 0 with no output on the untouched repo. It must still exit 0 after every task.

## Review Focus

- `loyalty` with `environment: live`: fails in the first steps, before any checkout or install, and the message names both values.
- `loyalty` selected but `PASSBOLT_RESOURCE_ID_LOYALTY` empty or unset: fails naming that secret, never builds plain staging.
- Unknown profile string reaching a reusable workflow (a `workflow_call` caller is not validated against the `choice` options): fails with a message listing the allowed values.
- `default` profile: override output is empty, Passbolt drift check still runs, artifact and job names are unchanged.
- A loyalty build and a plain staging build of the same branch must not queue behind each other (concurrency group includes the profile).

---

### Task 1: Profile resolver script, test and composite action

**Files:**
- Create: `.github/scripts/resolve-env-profile.sh`
- Create: `tests/resolve-env-profile.test.sh`
- Create: `.github/actions/check-env-profile/action.yml`

**Interfaces:**
- Produces: composite action `./.github/actions/check-env-profile` with inputs `environment`, `env-profile`, `loyalty-resource-id` (all strings, the last optional) and output `resource-id-override` (empty string for `default`, the loyalty resource id for `loyalty`).
- Produces: script `.github/scripts/resolve-env-profile.sh`, driven by env vars `ENVIRONMENT`, `ENV_PROFILE`, `LOYALTY_RESOURCE_ID`, `GITHUB_OUTPUT`; writes one line `override=<value>` to `$GITHUB_OUTPUT` and exits non-zero with an `::error::` line on any invalid combination.

- [ ] **Step 1: Write the failing test `tests/resolve-env-profile.test.sh`**

A plain bash test (no framework). A helper `run_case <name> <ENVIRONMENT> <ENV_PROFILE> <LOYALTY_RESOURCE_ID>` runs the script with those env vars and a temp `GITHUB_OUTPUT`, then records exit code, stdout and the output file. Cases and assertions:

  - `default_staging`: profile `default`, env `staging`, no id → exit 0, output file contains exactly `override=`.
  - `default_live`: profile `default`, env `live` → exit 0, `override=`.
  - `empty_profile_treated_as_default`: profile `` (empty), env `live` → exit 0, `override=`.
  - `loyalty_staging_ok`: profile `loyalty`, env `staging`, id `abc-123` → exit 0, `override=abc-123`.
  - `loyalty_live_rejected`: profile `loyalty`, env `live`, id `abc-123` → exit 1, stdout contains `loyalty` and `live` and `::error::`.
  - `loyalty_missing_secret`: profile `loyalty`, env `staging`, id `` → exit 1, stdout contains `PASSBOLT_RESOURCE_ID_LOYALTY`, output file has no `override=` line.
  - `unknown_profile`: profile `foo`, env `staging` → exit 1, stdout contains `default` and `loyalty` (the allowed values).

  The test prints `PASS <case>` / `FAIL <case>: <reason>` per case and exits 1 if any failed.

- [ ] **Step 2: Run it to verify it fails**

Run: `bash tests/resolve-env-profile.test.sh`
Expected: FAIL, the script `.github/scripts/resolve-env-profile.sh` does not exist yet (every case reports FAIL).

- [ ] **Step 3: Implement `.github/scripts/resolve-env-profile.sh`**

Bash with `set -euo pipefail`. Order of checks: (1) treat empty `ENV_PROFILE` as `default`; (2) `default` writes `override=` and exits 0; (3) a profile outside `default|loyalty` fails and lists the allowed values; (4) any non-default profile with `ENVIRONMENT != staging` fails naming both; (5) for `loyalty`, an empty `LOYALTY_RESOURCE_ID` fails naming the repository secret `PASSBOLT_RESOURCE_ID_LOYALTY`; otherwise write `override=$LOYALTY_RESOURCE_ID`. Errors use the `::error::` annotation form and `exit 1`. Use a `case` on the profile so a new profile is one new branch.

- [ ] **Step 4: Run the test to verify it passes**

Run: `bash tests/resolve-env-profile.test.sh`
Expected: seven `PASS` lines, exit code 0.

- [ ] **Step 5: Create the composite action `.github/actions/check-env-profile/action.yml`**

`runs.using: composite`, one step with `shell: bash` that runs `bash "$GITHUB_ACTION_PATH/../../scripts/resolve-env-profile.sh"` with env `ENVIRONMENT`, `ENV_PROFILE`, `LOYALTY_RESOURCE_ID` taken from the inputs and `id: resolve`. Output `resource-id-override` maps to `steps.resolve.outputs.override`. Input descriptions state that `env-profile` is `default` or `loyalty` and that non-default profiles are staging-only.

- [ ] **Step 6: Lint**

Run: `actionlint`
Expected: no output, exit 0.

---

### Task 2: `setup-env` accepts a resource override

**Files:**
- Modify: `.github/actions/setup-env/action.yml` (inputs block near line 12-48; "Fetch env from Passbolt" step; "Check Passbolt drift" step)

**Interfaces:**
- Consumes: `check-env-profile` output `resource-id-override` from Task 1.
- Produces: `setup-env` input `passbolt-resource-id-override` (string, optional, default `""`). Non-empty means: fetch that resource instead of the staging one, still writing `.env.stg`, and skip the drift check.

- [ ] **Step 1: Add the input `passbolt-resource-id-override`**

`required: false`, `default: ""`, description: replaces the staging resource for a non-default env profile; the content is still written to `.env.stg`.

- [ ] **Step 2: Apply the override in the "Fetch env from Passbolt" step**

Add `PASSBOLT_RESOURCE_ID_OVERRIDE: ${{ inputs.passbolt-resource-id-override }}` to the step env. After the existing missing-secret check and before `yarn tsx`, when the override is non-empty export it as `PASSBOLT_RESOURCE_ID_STAGING` and print `Using profile resource override for staging env.` (never print the id). The existing `staging`/`production` name mapping is unchanged, so the script still writes `.env.stg`.

- [ ] **Step 3: Skip the drift check when an override is present**

Add `if: inputs.passbolt-resource-id-override == ''` to the "Check Passbolt drift vs known-good baseline" step. The notify step after it already keys on `steps.passbolt-drift.outputs.drift == 'true'`, so it stays silent when the check is skipped. Add a one-line comment saying the baseline is the plain staging env, so a profile env would always report drift.

- [ ] **Step 4: Lint**

Run: `actionlint`
Expected: no output, exit 0 (no workflow passes the new input yet; it is optional).

---

### Task 3: Reusable workflows take `env_profile`

**Files:**
- Modify: `.github/workflows/_android.yml`
- Modify: `.github/workflows/_ios.yml`
- Modify: `.github/workflows/_ios_simulator.yml`

**Interfaces:**
- Consumes: `./.github/actions/check-env-profile` (Task 1) and `setup-env` input `passbolt-resource-id-override` (Task 2).
- Produces: each reusable workflow has a `workflow_call` input `env_profile` (string, `required: false`, `default: default`).

- [ ] **Step 1: Add the `env_profile` input to all three `workflow_call` blocks**

Description: `default or loyalty (loyalty is staging-only).`

- [ ] **Step 2: Add the early check step in all three**

Immediately after "Checkout CI repo" (the local action needs that checkout, and nothing slower may come before it), add a step "Check env profile" using `./.github/actions/check-env-profile` with `environment: ${{ inputs.environment }}`, `env-profile: ${{ inputs.env_profile }}`, `loyalty-resource-id: ${{ secrets.PASSBOLT_RESOURCE_ID_LOYALTY }}`, and `id: env-profile`.

- [ ] **Step 3: Feed the override into "Setup app env" in all three**

Add `passbolt-resource-id-override: ${{ steps.env-profile.outputs.resource-id-override }}` to each "Setup app env" step.

- [ ] **Step 4: Make job and artifact names carry the profile**

In each workflow define the suffix as `${{ inputs.env_profile != 'default' && format('-{0}', inputs.env_profile) || '' }}` (the truthy middle operand matters: `a && '' || b` would always yield `b`). Apply it to the artifact `name:` (`android-<kind>-<env><suffix>-<run_id>`, `ipa-<env>-<kind><suffix>-<run_id>`, `maestro-sim-<env><suffix>-<run_id>`) and to the job `name:` after the environment, as ` / <profile>` when not default. With `default` every name must stay identical to today's.

- [ ] **Step 5: Lint**

Run: `actionlint`
Expected: no output, exit 0. This also proves the input names match between the workflows and both actions, since actionlint reads local `action.yml` metadata.

- [ ] **Step 6: Check the default path is untouched**

Run: `git diff -U0 .github/workflows/_android.yml .github/workflows/_ios.yml .github/workflows/_ios_simulator.yml | grep -E '^[-+]' | grep -vE '^(\+\+\+|---)'`
Expected: every removed line (`-`) is one of the changed `name:` lines; no step other than the ones named above is added or removed.

---

### Task 4: Orchestrators and README

**Files:**
- Modify: `.github/workflows/internal-testing.yml`
- Modify: `.github/workflows/maestro.yml`
- Modify: `README.md` (entry-point table, secrets table, a short "Env profiles" section)

**Interfaces:**
- Consumes: `env_profile` input on `_android.yml`, `_ios.yml`, `_ios_simulator.yml` (Task 3).

- [ ] **Step 1: `internal-testing.yml`**

Add a `workflow_dispatch` input `env_profile`: `type: choice`, `default: default`, options `default`, `loyalty`, description noting loyalty is staging-only. Pass `env_profile: ${{ github.event.inputs.env_profile }}` to both the `ios` and `android` jobs. Change the concurrency group to `internal-${{ github.event.inputs.environment }}-${{ github.event.inputs.env_profile }}-${{ github.event.inputs.branch }}`.

- [ ] **Step 2: `maestro.yml`**

Add `workflow_dispatch` inputs `environment` (`type: choice`, options `live`, `staging`, `default: live`) and `env_profile` (same shape as above). Pass `environment: ${{ github.event.inputs.environment }}` instead of the hard-coded `live`, and `env_profile` to both jobs. Concurrency group becomes `maestro-${{ github.event.inputs.environment }}-${{ github.event.inputs.env_profile }}-${{ github.event.inputs.branch }}`. Update the header comment that says "Always live": it now defaults to live and can build staging.

- [ ] **Step 3: README**

Update the entry-point table rows for Internal Testing and Maestro (new inputs). Add `PASSBOLT_RESOURCE_ID_LOYALTY` to the repository-level secrets table ("Resource id holding the loyalty profile `.env` content; used only with `env_profile=loyalty`, staging only"). Add a short "Env profiles" section: what the input does, that content is written to `.env.stg`, bundle id and Firebase stay staging, the loyalty resource must be a full env (not a diff), and how to add a profile (a new `case` branch in `resolve-env-profile.sh`, a new `loyalty-resource-id`-style input on `check-env-profile`, a new option in the two orchestrators, a new secret, and a new case in the test).

- [ ] **Step 4: Full verification**

Run: `actionlint && bash tests/resolve-env-profile.test.sh`
Expected: `actionlint` prints nothing; the test prints seven `PASS` lines; both exit 0.

- [ ] **Step 5: Show the full diff for review**

Run: `git status --short && git diff --stat`
Expected: modified `README.md`, the five workflow files and `setup-env/action.yml`; new `check-env-profile/action.yml`, the script, the test, plus the two docs. No commit.

---

## After the plan (manual, by Aiden)

- Create the Passbolt resource with the full loyalty env and add the repository secret `PASSBOLT_RESOURCE_ID_LOYALTY` in GitHub.
- Merge the changes, then dispatch `Maestro test build` with `environment: staging`, `env_profile: loyalty`. This is the first real check of the workflow expressions (job/artifact names, concurrency group); `actionlint` only validates syntax and input names.
