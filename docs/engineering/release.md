# π Release and Recovery

Current production is local: the server runs on this Windows laptop as the
Docker Desktop Compose project `xiaoqi-single-server` and is exposed through a
Cloudflare Tunnel. Alibaba Cloud ECS and Cloud Assistant are retired. The old
controller is archived at
[`xiaoqi_harness/deploy/legacy/`](../../xiaoqi_harness/deploy/legacy/README.md)
and must not be used for production. Older documents under `docs/plans/`,
`docs/architecture/`, `docs/diagnostics/`, and the `docs/design/` history
describe earlier ECS deployments and are historical.

- Operational runbook (paths, health/tunnel/watchdog/power commands, manual
  activation, rollback, failure signatures):
  [local-runtime.md](local-runtime.md).
- Server, sandbox and environment details:
  [README.docker.md](../../xiaoqi_harness/deploy/README.docker.md).

## Single-version development policy

- During the solo-development stage, maintain one current product version.
  Treat the Flutter client, server code, API contract, and server deployment as
  one release rather than as independently managed versions.
- Every release must carry a shared release identifier and API contract
  version. Deployment must verify its exact target release and contract. For
  installed apps, check whether the server supports the operation and client
  contract. A different release identifier alone must not interrupt a supported
  operation.
- Changes to a client-server contract must retain the existing behavior used by
  supported, distributed clients. Verify affected flows with an already
  distributed client against the candidate server, and with the new client
  against the rollback server. Enforce authentication, tenant isolation and
  authorization for every supported contract. An incompatible operation should
  give the user an actionable update path. See
  [the Android update and compatibility design](../design/wechat-login-v1.md).
  The current server advertises and accepts only contract `54`.
- Run only the current release. Keep at most one non-running emergency restore
  point, replace it after each successful deployment, and remove all older
  images, tags, backups, staging uploads, and temporary files after health and
  data checks pass.
- The user is responsible for product decisions and client verification. The
  agent is responsible for version matching, server deployment, health and data
  checks, restoring the service on failure, cleanup, and a plain-language
  report of what actually succeeded.

## Third-party API credentials and client build checks

- Third-party model, book data, vision and mail API keys, AppSecrets, shared
  tokens and signing credentials live only in the server's private runtime
  environment (`single-server.env` on the local host). Flutter, native code and
  browsers reach third-party services only through authenticated π endpoints.
  Account sessions follow the platform's existing secure-storage rules.
- When adding or changing these APIs, configuration or build steps, check
  client source, native configuration, `BuildConfig`, `--dart-define`, assets
  and CI build arguments so no provider credential ships with the client.
  Server responses, logs and traces must not return or record credentials.
  The repository and deployment examples list variable names and purposes only.
- For every release that touches this area, inspect the actual package to be
  distributed (Dart, native code, assets), verify third-party calls go through
  the authenticated backend, and report only credential names and outcomes.
  Never print values. If a credential is found in a package, stop the release,
  fix the injection path, rotate the exposed credential, and re-verify the
  package and the service.

## Production topology (current, verified 2026-12-24)

- Runtime root: `D:\Pi-Runtime`. Not a Git repository.
- Live Compose directory:
  `D:\Pi-Runtime\restore-2026-12-21-HK\current\deploy`, containing
  `compose.yaml`, `compose.local.yaml`, and `single-server.env`. Container
  labels confirm this is the running project directory.
  - `compose.local.yaml` exists **only at runtime**. It adds the `gateway`
    service (`xiaoqi-caddy:local`, ports `127.0.0.1:18888->8080` and
    `127.0.0.1:18889->8081`), mounts
    `D:/Pi-Runtime/caddy-local/Caddyfile` and `D:/Pi-Runtime/updates`, and
    maps the app port to `127.0.0.1:18180`. The repository's `compose.yaml`
    has no `gateway` service; do not recreate the stack from the repository
    alone.
- Containers (Compose project `xiaoqi-single-server`, `restart: unless-stopped`):
  - `xiaoqi-single-server-app-1` — Dart API, `127.0.0.1:18180->8080`, healthy,
    data volume `xiaoqi-single-server_xiaoqi-data` -> `/var/lib/xiaoqi`.
  - `xiaoqi-single-server-gateway-1` — local Caddy wrapper image
    `xiaoqi-caddy:local`, `127.0.0.1:18888->8080` (app) and
    `127.0.0.1:18889->8081` (update files from `D:\Pi-Runtime\updates`).
  - `xiaoqi-single-server-sandbox-runner-1` — private sandbox executor,
    `xiaoqi-single-server_sandbox-results` volume.
- Public edge: Cloudflare Tunnel in `D:\Cloudflared` (`config.yml`): tunnel
  `xiaoqi-local` / `9af4aa8b-fec6-4602-b306-00e6898de46f`, mapping
  `pi.xiaoqiapp.cn` -> `http://localhost:18888` and
  `updates.xiaoqiapp.cn` -> `http://localhost:18889`. The tunnel is run by
  `D:\Cloudflared\start-tunnel.vbs` from the Startup folder, with the
  "Xiaoqi Cloudflare Tunnel Watchdog" scheduled task every 2 minutes. See
  [local-runtime.md](local-runtime.md) for health, power and recovery details.
- Active release record:
  `D:\Pi-Runtime\restore-2026-12-21-HK\current\.xiaoqi-artifact.json` (image
  manifest) and `.xiaoqi-release` (deployment marker). At the time of writing
  the loaded release is commit `82a19ed39f8ea92502a09ef015936370523eafde`,
  product release `2026-12-16-pi-agent`, contract `54`.
  - `/health` reports `release_id` = `2026-12-08-conversation-notes` (legacy
    Android id) and `deployed_release_id` = `2026-12-16-pi-agent`. Verify
    `deployed_release_id`, not the legacy `release_id`.
  - `D:\Pi-Runtime\release\unpacked` is the artifact loaded during the
    2026-12-22 bring-up; it is not the active Compose directory. The local
    prepare entry writes new candidates under
    `D:\Pi-Runtime\release\artifacts\<commit>\`.
- Secrets live only in the runtime `single-server.env`. The ignored
  `xiaoqi_harness/deploy/single-server.env` visible in a developer checkout is
  stale pre-migration material and must not be used or committed. Do not commit
  runtime environment files, credentials, data back up or artifacts.

## Release scope and responsibility

- During solo development, deployment is the agent's automatic responsibility,
  not a manual user step. After changing production server code under
  `xiaoqi_harness/genkit_server/`, runtime deployment files under
  `xiaoqi_harness/deploy/`, or a Flutter/server API contract, run the relevant
  checks and the local deployment entry
  (`xiaoqi_harness/deploy/deploy_current.ps1`), then complete the manual
  activation and verification in
  [local-runtime.md](local-runtime.md) before claiming completion.
- Do not deploy for Flutter-only UI changes, documentation-only changes,
  test-only changes, or comments/formatting that cannot affect the running
  service. When uncertain, inspect the actual diff and deploy only if the
  service or its API behavior can change.
- If required checks fail, do not deploy broken code. Fix the failure first; if
  it cannot be fixed within the task, leave the current healthy server
  untouched and report the blocker. If activation fails, use the restore point
  and verify the restored service is healthy.
- Every final report for a development task must say either “server deployed and
  verified” or “server deployment not needed”, with one plain-language reason.
  Do not present local implementation, automated tests, device verification and
  online verification as the same milestone.

## Build, artifact and reuse

- Commit the reviewed release to `main` and push normally; do not force-push or
  include unrelated work. GitHub Actions
  (`.github/workflows/server-release.yml`) builds the `server-release` artifact
  for the exact `main` commit. Do not create a separate build branch or an
  uncommitted source snapshot. An expired artifact may be rebuilt from the same
  `main` commit with `workflow_dispatch`; another branch or commit's artifact
  must never be substituted. Recheck `main` before activation.
- Artifact format: the downloaded `server-release` zip contains `release.tgz`
  and `release.sha256`; `release.tgz` contains `manifest.json`, `source.tgz`
  and `images.tar.gz`. The schema-2 manifest records `source_commit`,
  `release_id`, `api_contract_version`, image names/tags/IDs/OS/architecture,
  component source commits and input fingerprints, and the verification
  profile. Images are tagged `<name>:build-<commit>`. Keep server credentials
  and persistent data out of GitHub and the artifact.
- The build runner verifies an actual image export/import roundtrip before
  uploading. The server images come from CI; do not build the server or app
  images on the production host as a fallback. The local `xiaoqi-caddy:local`
  gateway image is a static local wrapper (Caddy binary plus the base image)
  and is not a release artifact.
- Select checks against the latest successful `main` whose workflow supports
  cumulative checking, not merely the previous commit. Failed or cancelled runs
  do not erase unverified changes. Bootstrap a new checking policy with a
  complete baseline.
- Reuse only verified images whose component input and base-image fingerprints
  match. Preserve actual component source commits and image IDs; build only
  changed or missing components. A release artifact still belongs to the exact
  current `main`, and image export/import verification remains mandatory. Scope
  business probes to affected behavior while keeping backup, health, contract,
  data verification and rollback for every actual activation.
- Official capability sources and releases live in
  `Yseven004/xiaoqi-capabilities`; package-only updates do not rebuild or
  deploy the host. Package installation/update is manual. Preserve installed
  history and versions bound to active work; the product's single-version
  cleanup policy must not delete capability versions referenced by work. A
  package version switch never rewinds user data or grants permissions.
- The full baseline, Linux isolated recovery and four-component reuse rules
  were originally validated on 2026-11-05
  (`docs/architecture/release-flow-validation-2026-11-05.md`, historical).
  Those build and artifact rules still apply; the delivery target is now local.

## Local deployment entry

`xiaoqi_harness/deploy/deploy_current.ps1` is the current entry point. It is
deliberately **prepare-only**:

- It requires a clean local `main` matching `origin/main` (push the reviewed
  commit with `-Push` if needed) and checks the client/server release and
  contract identifiers match.
- It runs read-only preflight checks: Docker engine, the live Compose
  directory, current container health, current local health and free disk space.
- It waits for the GitHub Actions artifact of the exact `main` commit, verifies
  its GitHub digest/size and commit identity, downloads it with
  `xiaoqi_harness/deploy/download_artifact.py` (the verified resumable
  downloader; the original copy lives in `D:\Pi-Runtime\setup`, and the repo
  copy is authoritative for the entry), unpacks it with
  `release_artifact.py unpack` (hashes, manifest, source and release identity),
  runs `docker load`, and verifies each loaded image's ID/OS/architecture
  against the manifest.
- It never retags `:local`, restarts a container, touches a data volume, edits
  the tunnel, or runs `docker compose up`. It prints the exact tag, compose and
  verification commands with the prepared commit filled in.
- It uses only these environment variable names for the downloader, set
  internally from Git Credential Manager and never printed or written to disk:
  `GITHUB_TOKEN`, `XIAOQI_ARTIFACT_API`, `XIAOQI_ARTIFACT_SHA256`,
  `XIAOQI_ARTIFACT_SIZE`, `XIAOQI_ARTIFACT_OUTPUT`,
  `XIAOQI_ARTIFACT_WORKERS`.
- `-Verify` is read-only. It checks the active manifest, the running
  app/sandbox-runner image IDs, and app/gateway/public health. Without
  `-ExpectedCommit` it checks the current `main` commit and requires the
  checkout's release/contract to match the active manifest. With
  `-ExpectedCommit <sha>` it checks that active commit using the manifest's
  release/contract, which also covers verifying a rollback.

The local switch, restore point, data verification, rollback and cleanup are
manual and documented step by step in
[local-runtime.md](local-runtime.md) (“Local release activation”, “Rollback”,
“Cleanup”). This is deliberate: the 2026-12-22 local bring-up was performed
manually, and no local scripted backup/rollback path has been verified. Do not
run the archived controller in `xiaoqi_harness/deploy/legacy/`.

## Verification gates

Activation is not complete until all of these pass:

- Compose shows `app` healthy, `sandbox-runner` healthy and `gateway` running.
- `http://127.0.0.1:18180/health`, `http://127.0.0.1:18888/health` and
  `https://pi.xiaoqiapp.cn/health` report `status=ok`,
  `deployed_release_id` equal to the target release, and
  `api_contract_version` equal to the target contract.
- `deploy_current.ps1 -Verify -ExpectedCommit <commit>` passes: the active
  manifest, running app/runner image IDs and the three health endpoints agree.
- Data checks: `verify_store.py --compare` against the restore point's
  `store.json`, SQLite integrity (`check_target_dbs.py`/`check_runner_dbs.py`),
  the synthetic `smoke_test.py` (temporary session, authenticated reads and a
  chat completion), and `postcheck.py` reporting no leftover marker sessions.
  `smoke_test.py` currently hardcodes contract `54`; update the runtime copy if
  the contract changes.
- Public health depends on the tunnel. Check local health before blaming the
  release: HTTP 530 / Cloudflare error 1033 means the tunnel is down, while a
  local 200 with public failure points at `cloudflared` or the watchdog, not at
  the application. HTTP 502/503 with the tunnel up points at the local origin.
- Report build, deployment, data and health verification separately and in
  plain language. Do not report “deployed and verified” before the public
  endpoint and data checks pass.

## Restore point, rollback and cleanup

- Keep exactly one non-running emergency restore point. Create it **before**
  retagging `:local`, under `D:\Pi-Runtime\restore-points\<timestamp>\`: current
  `:restore` image tags, copies of the `xiaoqi-data` and `sandbox-results`
  volumes, the `verify_store.py` manifest (`store.json`), the deploy files that
  may change, and the active manifest/release marker. Replace it after each
  successful deployment; remove older restore points.
- Never delete `D:\Pi-Runtime\restore-2026-12-21-HK`: it contains the live
  `current\deploy` directory. Its `xiaoqi-data\` and `sandbox-results\` are the
  original 2026-12-21 migration snapshot; treat them as the initial restore
  point until the first locally verified restore point exists, then they may be
  retired (never the `current\` tree).
- Automatic rollback was a feature of the retired ECS `release_manager.sh`; the
  local runtime has no scripted manager yet. Rollback is manual (exact commands
  in [local-runtime.md](local-runtime.md)): retag the `:restore` images back to
  `:local`, restore the previous deploy files and manifest/release marker, and
  start the stack. If activation failed before the new release served traffic,
  also restore the data volumes from the restore point; for an intentional
  rollback of an already-serving release, preserve current data, restore only
  images/config, and verify the data again.
- After a successful deployment, keep only the current release images
  (`:local` and its `:build-<commit>` tags), one `:restore` image set, and one
  restore point. Remove older build tags, older restore-point directories,
  older `release\artifacts\<commit>` downloads/unpacked trees, temporary logs
  and staging files. Keep `xiaoqi-caddy:local`, the data volumes, the live
  deploy directory and `single-server.env`. Never use `docker compose down -v`;
  it deletes the business data volume.

## Tunnel, watchdog and power

The tunnel, watchdog and host power settings are part of production. During the
beta the user chose laptop-style sleep: closing the lid sleeps the machine on
both AC and DC, opening the lid wakes it, battery auto-sleep is 1 hour, and AC
auto-sleep is disabled. While the host sleeps the service is intentionally
unavailable; after wake, Docker/containers resume and the watchdog restores the
tunnel automatically (usually within ~2 minutes), so no manual tunnel restart
is normally needed. The read/write `powercfg` commands and wake/availability
notes are in [local-runtime.md](local-runtime.md).

- Current policy (verified 2026-12-24 on Windows 11 26H2 build 26300.10251):
  `LIDACTION` AC=1, DC=1 (sleep); `STANDBYIDLE` AC=0 (never), DC=3600 (1 hour).
  Opening the lid wakes the machine: Kernel-Power 507 exits with reason `Lid`
  were logged at 18:57:12 on 2026-12-23 and 08:58:06 on 2026-12-24.
- Earlier on 2026-12-24 the AC (~10:05) and DC (~10:11) lid-close tests with
  lid = "do nothing" proved this host honors the lid policy (no 506/507 events,
  same `cloudflared` PID 27464, public `/health` 200). That configuration was
  superseded by the user's beta decision to sleep on lid close.
- Keep the general Modern Standby caveat: `powercfg /a` shows only S0 Low Power
  Idle on this host. Some Windows builds may enter Modern Standby unexpectedly;
  networking can pause while in that state. The watchdog task runs every 2
  minutes and restarts the tunnel wrapper if `cloudflared` and the wrapper are
  gone, or restarts only the managed connector if public health fails twice,
  the local origin is healthy and the tunnel repeatedly reports zero ready
  connections. See [direct transport and recovery](local-runtime.md#direct-tunnel-transport-2026-12-26).
  After a wake, give it ~2–4 minutes and retry the app. If
  local health is down too, check Docker Desktop and WSL2 (WSL2 can
  occasionally hang after Modern Standby). Re-check `powercfg /a` and the
  watchdog log after Windows updates. The watchdog logs the expected policy
  (`power policy ok: lid=1/1 standby=0/3600`) and `power policy changed: ...`
  when those values differ.
- Availability: for 24/7 availability keep the laptop plugged in with the lid
  open; closing the lid or leaving it unplugged and idle sleeps it, so the
  service is down until the lid is opened/wake. The mobile app keeps local
  data and retries sync when it returns to the foreground.
- Persistence: Docker Desktop is set to start at sign-in; containers use
  `restart: unless-stopped`; the Startup shortcut starts the tunnel wrapper and
  the scheduled task runs the watchdog in the user's interactive session. The
  watchdog task launches PowerShell through `D:\Cloudflared\run-watchdog.vbs`
  (`wscript.exe`, hidden window) so no terminal window appears every 2 minutes;
  the two `Xiaoqi ... Cleanup` tasks use
  `D:\Cloudflared\run-hidden-powershell.vbs`. Do not switch these tasks back to
  launching `powershell.exe` directly on this Windows Terminal-default build
  (observed and fixed 2026-12-24). There is no auto-logon: after a reboot
  someone must sign in before the service and tunnel come back.
- A transient `cloudflared` DNS refresh timeout was logged at 10:03:55 on
  2026-12-24 (`lookup region1.v2.argotunnel.com: i/o timeout`); it did not
  affect public health. Treat a single logout line as a warning, not a failure,
  but check public health and the watchdog log.

## Reporting

- Every final report for a development task must say “server deployed and
  verified” or “server deployment not needed”, with a plain-language reason.
- When a deployment is blocked or partially complete, state exactly what was
  prepared, what remains manual, and the current public/local health. Do not
  claim success while the switch, data checks or public verification are
  pending.
