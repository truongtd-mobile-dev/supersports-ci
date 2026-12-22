# supersports-ci

GitHub Actions CI pipeline for the Supersports React Native app.

App source lives in a private Gitea repo and is cloned into `real-code/` at
build time. Build logic (prebuild, gym, gradle) is driven by Fastlane — the
`Fastfile` lives in the app repo, not here.

---

## Entry Points

Four `workflow_dispatch` workflows appear in the **Actions** tab:

| Workflow | File | Inputs | Produces |
|---|---|---|---|
| **Internal Testing** | `internal-testing.yml` | `branch`, `environment` (staging\|live), `env_profile` (default\|loyalty) | iOS ad-hoc IPA + Android APK in parallel |
| **TestFlight** | `testflight.yml` | `branch`, `environment` (staging\|live), `env_profile` (default\|loyalty) | iOS TestFlight upload |
| **AAB** | `aab.yml` | `branch` | Android App Bundle (always live) |
| **Maestro** | `maestro.yml` | `branch`, `environment` (live\|staging, default live), `env_profile` (default\|loyalty) | iOS simulator `.app` + Android APK (arm64 + x86_64, runs on emulators), uploaded to Drive |

Default branch for all workflows: `develop`.

**Concurrency:** different branches always build in parallel. Same branch + same
environment queues (Internal Testing, AAB) or cancels the older run (TestFlight).

---

## Architecture

```
internal-testing.yml  ──┬──▶  .github/workflows/_ios.yml      (workflow_call)
testflight.yml       ───┘         └── composite actions (see below)
                        ┌──▶  .github/workflows/_android.yml   (workflow_call)
aab.yml              ───┘         └── composite actions (see below)

Composite actions (.github/actions/):
  checkout-source      — SSH trust + shallow clone from Gitea
  check-env-profile    — validates (environment, env_profile) and resolves the
                         Passbolt resource override for a non-default profile
  setup-env            — .env fetched from Passbolt (the only env source;
                         Firebase config is committed in the app repo)
  setup-js             — Node 24, node_modules cache, yarn install
  setup-ruby-fastlane  — Ruby 3.2.x (latest patch), gem cache, bundle install
  notify-failure       — POST failure notification to webhook
```

Each platform's build logic is defined **once** in its reusable workflow and
called by every entry point that needs it. Adding a new entry point requires
only a thin orchestrator — no duplication of steps.

The reusable workflows invoke:
```
bundle exec fastlane setup platform:<p> env:<e> kind:<k>
```
which dispatches to the correct Fastlane lane in the app repo's `Fastfile`.

---

## Cache Strategy

Bump the `v*` prefix in the relevant workflow to force a cold rebuild.

| Cache | Key inputs | Scope | ~Size |
|---|---|---|---|
| `yarn-v1` — node_modules | `yarn.lock` + OS + Node major | cross-platform | ~400 MB |
| `gem-v2` — fastlane gems | `Gemfile.lock` + runner image + Ruby install path | per-image, per-Ruby | ~33 MB |
| `cocoapods-v1` — pod downloads | `yarn.lock` + OS | iOS only | ~200 MB |
| `gradle-v1` — deps + build cache | `yarn.lock` + OS | Android only | ~500 MB |
| `cas-ios-v1` — Xcode compilation cache (LLVM CAS) | Xcode version + run id (rolling) | iOS device builds | grows over time |
| `android-build-v2` — `android/` | config hash + environment | per-env | ~300 MB |

**Config hash** covers: `app.config.js`, `app.json`, `plugins/**`, `patches/**`,
`yarn.lock`, `assets/logo-app/**`, `assets/braze/**`, `assets/checkout/**`,
`firebase/**`, `.env.stg`, `.env.live` (+ `assets/launchscreen-ios/**` for the
iOS simulator tree cache `ios-sim-build-v2`).

iOS device builds no longer cache the `ios/` tree. That cache was net-negative:
partial restores were deleted by `expo prebuild --clean`, and on exact hits the
prebuild rewrite bumped mtimes so xcodebuild recompiled anyway. Instead the
Fastfile enables Xcode compilation caching (`COMPILATION_CACHE_ENABLE_CACHING`)
and `_ios.yml` persists `CompilationCache.noindex` with a rolling key — it is
content-addressed, so it survives prebuild --clean and config changes.
Reference: v560ns cut native compile ~21m → ~6m with the same setup.

`android-build-v2` and `ios-sim-build-v2` have no `restore-keys` on purpose: a
partial restore reports `PREBUILD_CACHE_HIT=false`, so `expo prebuild --clean`
wipes what was just downloaded — only exact hits are worth restoring.
`PREBUILD_CACHE_HIT` is still passed to Fastlane on Android and on the Maestro
simulator build (which keeps its own `ios/` tree cache in `_ios_simulator.yml`)
to skip `--clean` on exact hits.

The Xcode version is defined once by the `XCODE_VERSION` repo variable
(Settings → Actions → Variables), falling back to `26.3`. The CAS cache key and
both Select Xcode steps share that expression, so bumping Xcode cannot silently
desync the cache key from the toolchain. The app repo's Fastfile pins the CAS
store location with `COMPILATION_CACHE_CAS_PATH` to the exact path `_ios.yml`
caches, and a post-build step warns when the store was not populated —
**merge Fastfile changes and workflow changes together**; a version mismatch
degrades to permanently-cold (but green) builds.

---

## Secrets & Variables

### Repository-level (available to all environments)

| Name | Description |
|---|---|
| `SSH_PRIVATE_KEY` | ED25519 private key with read access to the Gitea app repo |
| `PRIVATE_HOST` | Gitea hostname without port (e.g. `git.example.com`) |
| `PRIVATE_REPO_PATH` | Repo path on Gitea (e.g. `org/repo.git`) |
| `NOTIFICATION_WEBHOOK_URL` | Webhook URL for build failure notifications |
| `DRIVER_KEY_JSON` | Google service-account JSON for Drive artifact uploads |
| `PASSBOLT_BASE_URL` | Passbolt server URL — `.env` is always fetched from Passbolt (single source of truth with local dev; no fallback) |
| `PASSBOLT_USER_ID` | Passbolt user id (uuid) owning the env resources |
| `PASSBOLT_PRIVATE_KEY_ARMORED` | Armored OpenPGP private key of that user |
| `PASSBOLT_PASSPHRASE` | Base64-encoded key passphrase (same encoding as local `.env.passbolt`) |
| `PASSBOLT_RESOURCE_ID_STAGING` | Resource id holding the staging `.env` content |
| `PASSBOLT_RESOURCE_ID_PRODUCTION` | Resource id holding the production `.env` content |
| `PASSBOLT_RESOURCE_ID_LOYALTY` | Resource id holding the loyalty profile `.env` content. Used only with `env_profile=loyalty` (staging only) |

### Environment-scoped — `staging` and `live`

| Name | Used by | Description |
|---|---|---|
| `MATCH_GIT_URL` | iOS | SSH URL of the fastlane Match certificates repo |
| `MATCH_PASSWORD` | iOS | Passphrase for the Match repo |
| `TEAM_ID` | iOS | Apple Developer Team ID |
| `DIAWI_API_TOKEN` | iOS adhoc | Diawi upload token for ad-hoc IPA distribution |
| `ASC_API_KEY_JSON` | iOS TestFlight | App Store Connect API key JSON (`key_id`, `issuer_id`, `key`) |
| `ANDROID_KEYSTORE_BASE64` | Android live | Base64-encoded `.jks` release keystore |
| `ANDROID_KEYSTORE_PASSWORD` | Android live | Keystore password |
| `ANDROID_KEY_ALIAS` | Android live | Key alias |
| `ANDROID_KEY_PASSWORD` | Android live | Key password |

### Repository variables (non-secret)

| Name | Description |
|---|---|
| `GG_DRIVE_FOLDER_ID` | Root Google Drive folder ID for artifact uploads |
| `PROJECT_NAME` | Project name used in Drive folder structure and notifications |

---

## Env Profiles

`env_profile` (Internal Testing, TestFlight and Maestro) builds the **staging** app with a
different `.env`. `default` is the normal build. `loyalty` fetches the env from
the Passbolt resource in `PASSBOLT_RESOURCE_ID_LOYALTY` instead of the staging
one, but still writes it to `.env.stg`, so the bundle id, Firebase config and
signing stay exactly those of staging. A loyalty build installed over a plain
staging build replaces it.

- A non-default profile only works with `environment: staging`; the run fails in
  its first steps otherwise, and also when the secret is missing (it never falls
  back to the plain staging env).
- The loyalty resource must hold a **complete** env, not a diff. When staging gets
  a new key, add it to the loyalty resource too (the app's build guard fails early
  on a missing required key).
- The Passbolt drift check is skipped for a profile build, since its baseline is
  the plain staging env.
- Job and artifact names carry the profile (for example
  `android-maestro-staging-loyalty-<run_id>`). Drive and Diawi file names come
  from the app repo's Fastfile and do not. **Drive files are overwritten:** the
  Fastfile updates a same-named file in place, so on the same day a Maestro run
  for another environment/profile (Android `app-release.apk`; iOS `SSP*.app.zip`
  for staging and loyalty) replaces the previous one under
  `PROJECT_NAME/maestro/<DDMMYYYY>/`, and the Mattermost link then points at
  whichever run finished last. Internal Testing does the same with `staging.ipa`
  per branch. When both variants are built close together, take the file from the
  run's GitHub artifact instead of the Drive link.
- A TestFlight build with a profile uses the staging bundle id, so it lands on
  the same App Store Connect record as a plain staging build. Testers tell them
  apart only by build number, and installing one replaces the other. The upload
  cannot be fully withdrawn once it is on App Store Connect.
- AAB does not take a profile.

To add a profile: add a branch to `.github/scripts/resolve-env-profile.sh`, an
input for its secret on `check-env-profile`, an option in `internal-testing.yml`,
`testflight.yml` and `maestro.yml`, the secret itself, and a case in
`tests/resolve-env-profile.test.sh` (run it with
`bash tests/resolve-env-profile.test.sh`).

---

## Adding a New Entry Point

1. Create a thin orchestrator in `.github/workflows/`.
2. Call `_ios.yml` and/or `_android.yml` via `uses: ./.github/workflows/_<platform>.yml`.
3. Pass `branch`, `environment`, and `kind` inputs. Add `secrets: inherit`.

No changes to reusable workflows or composite actions are needed unless the
build logic itself changes.
