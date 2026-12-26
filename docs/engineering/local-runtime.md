# Local runtime runbook (π production)

Current production is a local Windows host running Docker Desktop Compose and a
Cloudflare Tunnel. This page is the on-call checklist and the manual
release/rollback runbook. Release rules and the deployment entry are described
in [release.md](release.md); server/sandbox/environment details are in
[README.docker.md](../../xiaoqi_harness/deploy/README.docker.md).

The stack was verified on 2026-12-24 (Windows 11 Home China 26H2, build
26300.10251). Tunnel recovery changed on 2026-12-26. Do not deploy from
a host where the local stack or tunnel is not healthy.

## Where things live

| Path | Role |
| --- | --- |
| `D:\Pi-Runtime` | Runtime root (not a Git repository) |
| `D:\Pi-Runtime\restore-2026-12-21-HK\current\deploy` | **Live Compose directory** (`compose.yaml`, `compose.local.yaml`, `single-server.env`) |
| `D:\Pi-Runtime\restore-2026-12-21-HK\current\.xiaoqi-artifact.json` | Active image manifest (`source_commit`, images) |
| `D:\Pi-Runtime\restore-2026-12-21-HK\current\.xiaoqi-release` | Active deployment marker |
| `D:\Pi-Runtime\restore-2026-12-21-HK\xiaoqi-data`, `sandbox-results` | Original 2026-12-21 migration snapshot (not the live volumes) |
| `D:\Pi-Runtime\restore-2026-12-21-HK\current\genkit_server` | Source snapshot from the migration; not used at runtime |
| `D:\Pi-Runtime\caddy-local` | Local gateway build dir (`Caddyfile`, `Dockerfile`, `caddy`) |
| `D:\Pi-Runtime\updates` | Update site files (`latest.json` + APK), read-only mount `/srv/updates` |
| `D:\Pi-Runtime\release\unpacked` | Artifact loaded during the 2026-12-22 bring-up (not the active Compose directory) |
| `D:\Pi-Runtime\release\artifacts\<commit>\` | New candidates written by `deploy_current.ps1` (`server-release.zip`, `files`, `unpacked`) |
| `D:\Pi-Runtime\setup` | Runtime-only verification tools: `smoke_test.py`, `postcheck.py`, `compare_trees.py`, `check_target_dbs.py`, `check_runner_dbs.py`, original `download_artifact.py` |
| `D:\Pi-Runtime\android`, `android-signing` | Local APKs and release signing material |
| `D:\Cloudflared` | `cloudflared.exe`, `config.yml`, `state\`, `logs\`, `start-tunnel.vbs`, `watchdog.ps1`, `run-watchdog.vbs`, `run-hidden-powershell.vbs` |
| `xiaoqi_harness\deploy\deploy_current.ps1` | Local prepare/verify entry (repo); it does **not** activate |
| `xiaoqi_harness\deploy\download_artifact.py` | Repo copy of the verified resumable artifact downloader |
| `xiaoqi_harness\deploy\legacy\` | Retired ECS controller; do not run |

The repository's `compose.yaml` has no `gateway` service. The running gateway
is added by the runtime-only `compose.local.yaml`: `xiaoqi-caddy:local`,
`127.0.0.1:18888->8080` (app), `127.0.0.1:18889->8081` (update files),
`D:/Pi-Runtime/caddy-local/Caddyfile` -> `/etc/caddy/Caddyfile`,
`D:/Pi-Runtime/updates` -> `/srv/updates`. Keep those files; do not recreate
the stack from the repo's Compose files alone.

The live environment file is
`D:\Pi-Runtime\restore-2026-12-21-HK\current\deploy\single-server.env`
(`XIAOQI_PUBLIC_HOST=pi.xiaoqiapp.cn` and the secrets). The ignored
`xiaoqi_harness\deploy\single-server.env` in a developer checkout is stale
ECS-era material. Never copy secrets into the repo, an artifact, a log or chat.

## Health and status checks

```powershell
# Public edge (includes the Cloudflare Tunnel). Expect status=ok and the
# deployed_release_id/api_contract_version of the active manifest.
curl.exe -sS --max-time 25 https://pi.xiaoqiapp.cn/health

# Local origin (gateway and app)
curl.exe -sS --max-time 15 http://127.0.0.1:18888/health
curl.exe -sS --max-time 15 http://127.0.0.1:18180/health

# Update site (Android manifest)
curl.exe -sS --max-time 20 -A 'xiaoqi-app-updater/1.0' https://updates.xiaoqiapp.cn/latest.json

# Containers (run from the live Compose directory)
Set-Location 'D:\Pi-Runtime\restore-2026-12-21-HK\current\deploy'
docker compose -f .\compose.yaml -f .\compose.local.yaml --env-file .\single-server.env ps

# Which Compose directory is actually running? (Inspect the labels.)
docker inspect --format '{{json .Config.Labels}}' xiaoqi-single-server-app-1
```

Expected on 2026-12-24: `app` running/healthy, `sandbox-runner`
running/healthy, `gateway` running. `/health` reports
`release_id=2026-12-08-conversation-notes` (legacy Android id),
`deployed_release_id=2026-12-16-pi-agent`, `api_contract_version=54`. Verify
`deployed_release_id`, not the legacy `release_id`.

Read-only end-to-end verification (active manifest + running image IDs + app /
gateway / public health):

```powershell
Set-Location 'C:\Users\20833\Desktop\xiaoqi_app'
powershell -ExecutionPolicy Bypass -File .\xiaoqi_harness\deploy\deploy_current.ps1 -Verify -ExpectedCommit 82a19ed39f8ea92502a09ef015936370523eafde
```

Without `-ExpectedCommit`, `-Verify` checks the current `main` commit and
requires the checkout's release/contract to match the active manifest. With
`-ExpectedCommit <sha>` it checks that specific active commit (use this for the
commit the manifest records, including after a rollback).

## Cloudflare Tunnel

- Config: `D:\Cloudflared\config.yml` — tunnel `xiaoqi-local` /
  `9af4aa8b-fec6-4602-b306-00e6898de46f`; `pi.xiaoqiapp.cn` ->
  `http://localhost:18888`; `updates.xiaoqiapp.cn` -> `http://localhost:18889`;
  fallback 404. Credentials: `D:\Cloudflared\state\9af4aa8b-....json`.
  `%USERPROFILE%\.cloudflared` is a junction to `D:\Cloudflared\state`.
- `D:\Cloudflared\start-tunnel.vbs` runs `cloudflared.exe tunnel --config
  D:\Cloudflared\config.yml --no-autoupdate --logfile
  D:\Cloudflared\logs\cloudflared.log run xiaoqi-local`, waiting and restarting
  every 5 seconds. The wrapper (`wscript.exe`) is started at sign-in by the
  Startup shortcut `Xiaoqi Cloudflare Tunnel.lnk`.
- The scheduled task `Xiaoqi Cloudflare Tunnel Watchdog` runs
  `wscript.exe //B "D:\Cloudflared\run-watchdog.vbs"` every 2 minutes in the
  user's interactive session. The VBS launcher starts `powershell.exe
  -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File
  "D:\Cloudflared\watchdog.ps1"` with a hidden window (exit code is passed
  through). Do not change the task back to launching `powershell.exe` directly:
  on this 26H2 build Windows Terminal is the default console host and a terminal
  window flashes every 2 minutes (observed and fixed 2026-12-24).
  It starts the wrapper if both processes are missing. It leaves a working
  connector alone if the public probe fails but the local tunnel reports any
  ready connections. It restarts only the matching connector if public health
  fails twice, the gateway is healthy, readiness repeatedly reports zero, and
  the process identity is unchanged. Allow 60 seconds at startup and a
  five-minute cooldown between forced restarts. The VBS stays running.
  See `logs\watchdog.log`, `logs\cloudflared.log` and
  `state\watchdog-last-restart` under `D:\Cloudflared`.

### Direct tunnel transport (2026-12-26)

The host sometimes routes synthetic addresses for both Cloudflare regions
over Wi-Fi. This drops all connections together. The tunnel uses its own
`edge-bind-address` and both regions' real IPv4 endpoints on port 7844.
Windows routes, system DNS and other applications are outside its scope.
The only FlClash addition is
`AND,((PROCESS-PATH,D:\Cloudflared\cloudflared.exe),(DST-PORT,7844)),DIRECT`.
The independently verified path is the connector's physical interface binding.
The watchdog refreshes that binding when the physical address disappears and
a new one is available. It takes effect at the next connector start.

If the desktop probe times out while connections are ready, check public
health and the update site from a phone. Compare the public hostname's
resolved address with the active routes. A WLAN route to the synthetic
address range can break the desktop probe even when phone requests succeed.
On this host, the existing FlClash listener on loopback port 7890 can be
used for a second check from a single verification process. Leave global
network settings alone. Still verify the expected commit, gateway, and
public response before deployment.

Keep `protocol: auto`. Direct HTTP/2 failed locally. QUIC registered four
connections. A precheck can report failed candidate IPs even when the live
connector is healthy. Verify `/ready`, registered connections, and phone access.
`edge` is a version-specific cloudflared option. Review the configured addresses
against both `region1.v2.argotunnel.com` and `region2.v2.argotunnel.com` using
the physical adapter's DNS and [Cloudflare's endpoint list](https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/configure-tunnels/tunnel-with-firewall/)
if the endpoints or cloudflared version change. Revalidate ingress before
restarting. Keep certificate checks enabled.

The pre-change files are `config.yml.before-http2-20261226` and
`watchdog.before-http2-20261226.ps1` in the runtime directory. If reverting,
retain current ingress and credentials, remove the transport overrides and
restore the matching watchdog. Disable only the added FlClash rule. No
Docker data or app account data participates in this change.

Check status:

```powershell
Get-Process cloudflared,wscript -ErrorAction SilentlyContinue | Select-Object ProcessName,Id,StartTime
curl.exe --noproxy '*' -sS --max-time 3 http://127.0.0.1:20241/ready
Get-NetUDPEndpoint -OwningProcess (Get-Process cloudflared).Id | Group-Object LocalAddress
& 'D:\Cloudflared\cloudflared.exe' tunnel info xiaoqi-local
Get-Content -LiteralPath 'D:\Cloudflared\logs\watchdog.log' -Tail 20
Get-Content -LiteralPath 'D:\Cloudflared\logs\cloudflared.log' -Tail 20
Get-ScheduledTaskInfo -TaskName 'Xiaoqi Cloudflare Tunnel Watchdog' | Select-Object LastRunTime,LastTaskResult,NextRunTime
```

Start or restart the tunnel (only when public health is failing; a running
service does not need this):

```powershell
# Start the wrapper if it is absent (it restarts cloudflared itself).
Start-Process -FilePath 'C:\Windows\System32\wscript.exe' -ArgumentList '"D:\Cloudflared\start-tunnel.vbs"' -WorkingDirectory 'D:\Cloudflared' -WindowStyle Hidden

# Run the guarded check. Avoid killing processes by name.
powershell -NoProfile -ExecutionPolicy Bypass -File 'D:\Cloudflared\watchdog.ps1'
```

After any action, re-check `tunnel info`, `Get-Process`, and
`https://pi.xiaoqiapp.cn/health`. Do not edit `config.yml` without a backup
(`config.yml.bak-20261223-updates` records the 2026-12-23 update-site change);
the DNS route for `pi.xiaoqiapp.cn` and `updates.xiaoqiapp.cn` belongs to the
tunnel and must not be changed casually.

## Power, lid close and persistence

Beta policy (user decision 2026-12-24): laptop-style sleep. Closing the lid
sleeps the machine on AC and DC; opening the lid wakes it. Battery auto-sleep is
1 hour; AC auto-sleep is disabled so a plugged-in, lid-open laptop keeps
serving. `SCHEME_BALANCED` values at the time of writing: lid AC=1, DC=1
(1 = sleep); `STANDBYIDLE` AC=0 (never), DC=3600 (1 hour); `powercfg /a` shows
only S0 Low Power Idle (Modern Standby); hibernation is disabled. While the host
sleeps the service is intentionally unavailable; after wake the watchdog
restores the tunnel (usually within ~2 minutes) and the app retries sync when it
returns to the foreground.

Read:

```powershell
powercfg /getactivescheme
powercfg /q SCHEME_CURRENT SUB_SLEEP STANDBYIDLE      # AC/DC index 0 = never
powercfg /a                                           # available sleep states

# The lid action is hidden from "powercfg /q" on this build. Read it from the
# active scheme's registry values (same data as the power API):
$scheme = [regex]::Match((powercfg /getactivescheme), '[0-9a-f-]{36}').Value
Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Control\Power\User\PowerSchemes\$scheme\4f971e89-eebd-4455-a8de-9e59040e7347\5ca83367-6e45-459f-a27b-476b1d01c936" |
  Select-Object ACSettingIndex, DCSettingIndex      # 0 = do nothing, 1 = sleep
```

Write the current beta policy (requires the user's approval; not part of a
deployment):

```powershell
powercfg /change standby-timeout-ac 0      # plugged in: never auto-sleep
powercfg /change standby-timeout-dc 60     # battery: auto-sleep after 60 min
powercfg /setacvalueindex SCHEME_CURRENT SUB_BUTTONS LIDACTION 1
powercfg /setdcvalueindex SCHEME_CURRENT SUB_BUTTONS LIDACTION 1
powercfg /setactive SCHEME_CURRENT
# If the LIDACTION alias is not accepted on this build, use the explicit GUID form:
#   powercfg /setacvalueindex SCHEME_CURRENT 4f971e89-eebd-4455-a8de-9e59040e7347 5ca83367-6e45-459f-a27b-476b1d01c936 1
#   powercfg /setdcvalueindex SCHEME_CURRENT 4f971e89-eebd-4455-a8de-9e59040e7347 5ca83367-6e45-459f-a27b-476b1d01c936 1
# If hibernation is enabled: powercfg /change hibernate-timeout-ac 0
# 24/7 server mode instead: LIDACTION 0 on AC+DC and standby-timeout 0 on AC+DC.
```

Verified history on 2026-12-24 on Windows 11 26H2 build 26300.10251:

- AC lid-close test (~10:05) and DC lid-close test (~10:11, unplugged, lid
  closed ~20 s, re-opened, re-plugged 10:12:22) with lid = "do nothing": no
  Kernel-Power 506/507 events, `cloudflared` PID stayed 27464 (started 09:28:49),
  public `/health` stayed 200. This proved the host honors the lid policy; the
  policy was then changed to lid = sleep per the user's beta decision.
- Opening the lid wakes this host: Kernel-Power 507 exits with reason `Lid` were
  logged at 18:57:12 on 2026-12-23 and 08:58:06 on 2026-12-24.

Keep the Modern Standby caveat: only S0 Low Power Idle is available on this
host. Some Windows builds can still enter Modern Standby unexpectedly, which may
pause networking until resume. Waking from sleep is not a deployment: give the
watchdog ~2 minutes to restore the tunnel (it starts when available after wake),
and if local health (`127.0.0.1:18888` / `18180`) is also down, check Docker
Desktop and WSL2 (WSL2 can occasionally hang after Modern Standby; restart
Docker Desktop if needed). No manual tunnel restart is normally needed. After a
reboot someone must still sign in (no auto-logon). For 24/7 availability keep
the laptop plugged in with the lid open. The watchdog writes
`power policy ok: lid=1/1 standby=0/3600 (lid close sleeps, battery sleeps
after 1h, AC never sleeps)` for the beta policy and `power policy changed: ...`
whenever those values differ, so check `D:\Cloudflared\logs\watchdog.log` if
public health fails after a Windows update.

Persistence caveats:

- Docker Desktop `AutoStart` is `true`; containers use `restart: unless-stopped`.
- The Startup shortcut and the watchdog task run in the signed-in user's
  session, and there is no auto-logon (`AutoAdminLogon` is not set). After a
  reboot, someone must sign in before Docker Desktop, the compose stack and the
  tunnel start. Check `docker info`, the containers, then the tunnel.
- The watchdog task is a repeating time trigger, “start when available”,
  interactive user, and does not stop on battery.

## Local release activation (manual)

`xiaoqi_harness/deploy/deploy_current.ps1` prepares and verifies the exact
commit's artifact and images and prints the commands below. It does **not**
activate. The 2026-12-22 local bring-up used the artifact-load, tag,
compose-up and smoke/verify steps below manually; the restore-point backup and
rollback steps are documented here but have not yet been exercised on this
host. There is no local `release_manager` equivalent, so keep the restore point
and follow the order.

Run from the repository root after the prepare succeeds. Substitute the full
commit printed by the prepare.

```powershell
$C = '<full 40-char commit from deploy_current.ps1>'
$deploy = 'D:\Pi-Runtime\restore-2026-12-21-HK\current\deploy'
$currentDir = Split-Path -Parent $deploy
$artifact = "D:\Pi-Runtime\release\artifacts\$C\unpacked"
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$restore = "D:\Pi-Runtime\restore-points\$stamp"
```

1. Create the single restore point. The app and sandbox-runner are stopped
   while the volumes are copied, so public health will fail during this short
   window; keep it brief.

```powershell
New-Item -ItemType Directory -Force "$restore\deploy" | Out-Null
Copy-Item -LiteralPath "$currentDir\.xiaoqi-artifact.json" -Destination "$restore\active-artifact.json"
Copy-Item -LiteralPath "$currentDir\.xiaoqi-release" -Destination "$restore\active-release.txt"
Copy-Item -LiteralPath "$deploy\compose.yaml", "$deploy\compose.local.yaml" -Destination "$restore\deploy\"

foreach ($name in 'xiaoqi-genkit-server','xiaoqi-sandbox-runner','xiaoqi-code-sandbox','xiaoqi-sandbox-proxy') {
    docker tag "${name}:local" "${name}:restore"
}

Set-Location $deploy
docker compose -f .\compose.yaml -f .\compose.local.yaml --env-file .\single-server.env stop app sandbox-runner
New-Item -ItemType Directory -Force "$restore\xiaoqi-data", "$restore\sandbox-results" | Out-Null
docker run --rm --entrypoint sh -v 'xiaoqi-single-server_xiaoqi-data:/data:ro' -v "${restore}\xiaoqi-data:/backup" xiaoqi-genkit-server:local -c 'cp -a /data/. /backup/'
docker run --rm --entrypoint sh -v 'xiaoqi-single-server_sandbox-results:/data:ro' -v "${restore}\sandbox-results:/backup" xiaoqi-genkit-server:local -c 'cp -a /data/. /backup/'
# Verify the snapshot is readable and matches the volume before using it.
docker run --rm --entrypoint python3 -v 'xiaoqi-single-server_xiaoqi-data:/data' -v "${deploy}:/deploy:ro" -v "${restore}:/backup" xiaoqi-genkit-server:local /deploy/verify_store.py --root /data --output /backup/store.json
docker run --rm --entrypoint python3 -v "${restore}\xiaoqi-data:/source:ro" -v 'xiaoqi-single-server_xiaoqi-data:/target:ro' -v 'D:\Pi-Runtime\setup:/setup:ro' xiaoqi-genkit-server:local /setup/compare_trees.py
```

2. If the release changed `compose.yaml` or the gateway config, review the
   artifact's `source\deploy\compose.yaml` against
   `$deploy\compose.yaml` and merge only reviewed changes; always keep
   `compose.local.yaml`, `single-server.env`, `D:\Pi-Runtime\caddy-local\Caddyfile`
   and the `D:\Pi-Runtime\updates` mount. Validate before starting:

```powershell
Set-Location $deploy
docker compose -f .\compose.yaml -f .\compose.local.yaml --env-file .\single-server.env config --quiet
docker run --rm --entrypoint caddy -v 'D:/Pi-Runtime/caddy-local/Caddyfile:/etc/caddy/Caddyfile:ro' -v 'D:/Pi-Runtime/updates:/srv/updates:ro' xiaoqi-caddy:local validate --config /etc/caddy/Caddyfile --adapter caddyfile
```

3. Tag and activate. Add `--force-recreate gateway` only when the gateway
   config/image changed; the Caddyfile is a bind mount, so reload/recreate the
   gateway when its contents change.

```powershell
foreach ($name in 'xiaoqi-genkit-server','xiaoqi-sandbox-runner','xiaoqi-code-sandbox','xiaoqi-sandbox-proxy') {
    docker tag "${name}:build-$C" "${name}:local"
}
Copy-Item -LiteralPath "$artifact\manifest.json" -Destination "$currentDir\.xiaoqi-artifact.json" -Force
Set-Content -LiteralPath "$currentDir\.xiaoqi-release" -Value ("{0}-{1}" -f $stamp, $C.Substring(0, 7)) -Encoding ascii
docker compose -f .\compose.yaml -f .\compose.local.yaml --env-file .\single-server.env up -d --no-build --pull never app sandbox-runner gateway
```

`$currentDir\genkit_server` is only a record snapshot and is not mounted at
runtime. If you want it to match the new release, move the old directory aside
and copy `$artifact\source\genkit_server` there after activation; nothing in
the running stack reads it.

4. Verify health and identity first:

```powershell
Set-Location 'C:\Users\20833\Desktop\xiaoqi_app'
powershell -ExecutionPolicy Bypass -File .\xiaoqi_harness\deploy\deploy_current.ps1 -Verify -ExpectedCommit $C
curl.exe -sS --max-time 25 https://pi.xiaoqiapp.cn/health
```

5. Data checks. The synthetic session/chat smoke test creates and removes a
   temporary session; run the manifest compare before the smoke test, then
   confirm no marker session remains. `smoke_test.py` hardcodes contract `54`;
   update `D:\Pi-Runtime\setup\smoke_test.py` if the contract changes.

```powershell
Set-Location $deploy
$appId = (docker compose -f .\compose.yaml -f .\compose.local.yaml --env-file .\single-server.env ps -q app).Trim()
# Logical data comparison with the pre-activation snapshot.
docker run --rm --entrypoint python3 -v 'xiaoqi-single-server_xiaoqi-data:/data' -v "${deploy}:/deploy:ro" -v "${restore}:/backup:ro" xiaoqi-genkit-server:local /deploy/verify_store.py --root /data --compare /backup/store.json
# SQLite integrity for app and runner databases.
docker run --rm --entrypoint python3 -v 'xiaoqi-single-server_xiaoqi-data:/biz:ro' -v 'xiaoqi-single-server_sandbox-results:/runner:ro' -v 'D:\Pi-Runtime\setup:/setup:ro' xiaoqi-genkit-server:local /setup/check_target_dbs.py
# Temporary session + read-only API + chat completion (direct to app).
docker run --rm --network "container:$appId" --entrypoint python3 -v 'xiaoqi-single-server_xiaoqi-data:/var/lib/xiaoqi' -v 'D:\Pi-Runtime\setup:/setup:ro' xiaoqi-genkit-server:local /setup/smoke_test.py
docker run --rm --entrypoint python3 -v 'xiaoqi-single-server_xiaoqi-data:/var/lib/xiaoqi' -v 'D:\Pi-Runtime\setup:/setup:ro' xiaoqi-genkit-server:local /setup/postcheck.py
```

Optional public smoke path (also works against the tunnel):

```powershell
docker run --rm -e 'XIAOQI_SMOKE_BASE=https://pi.xiaoqiapp.cn' --entrypoint python3 -v 'xiaoqi-single-server_xiaoqi-data:/var/lib/xiaoqi' -v 'D:\Pi-Runtime\setup:/setup:ro' xiaoqi-genkit-server:local /setup/smoke_test.py
```

If `postcheck.py` reports `marker_sessions`, remove the leftover temporary
sessions before continuing: rows under `auth-beta/session/` whose JSON has
`"_local_smoke_session": true` (the smoke test adds them only for its run).

6. Cleanup after every check passes. Keep the current `:local` images and their
   `:build-$C` tags, one `:restore` set, one restore point, `xiaoqi-caddy:local`,
   the data volumes, the live deploy directory and `single-server.env`. Remove
   older build tags, older `D:\Pi-Runtime\restore-points\*` directories, older
   `D:\Pi-Runtime\release\artifacts\<old>\` trees and temporary logs. Inspect
   before deleting:

```powershell
docker image ls --format '{{.Repository}}:{{.Tag}}' |
  Where-Object { $_ -match '^xiaoqi-(genkit-server|sandbox-runner|code-sandbox|sandbox-proxy):' }
Get-ChildItem 'D:\Pi-Runtime\restore-points' -Directory
```

Never delete `D:\Pi-Runtime\restore-2026-12-21-HK` (it contains the live
`current\deploy`). Its data subdirectories are the original migration snapshot
and become redundant once the first local restore point is verified. Never run
`docker compose down -v`.

## Rollback (manual)

`$restore` is the restore point created before the failed activation; its
`active-artifact.json` records the previous commit.

```powershell
$restore = 'D:\Pi-Runtime\restore-points\<timestamp created before activation>'
$previousCommit = (Get-Content -Raw -LiteralPath "$restore\active-artifact.json" | ConvertFrom-Json).source_commit
$deploy = 'D:\Pi-Runtime\restore-2026-12-21-HK\current\deploy'
$currentDir = Split-Path -Parent $deploy
Set-Location $deploy
docker compose -f .\compose.yaml -f .\compose.local.yaml --env-file .\single-server.env stop app sandbox-runner
Copy-Item -LiteralPath "$restore\deploy\compose.yaml", "$restore\deploy\compose.local.yaml" -Destination $deploy -Force
Copy-Item -LiteralPath "$restore\active-artifact.json" -Destination "$currentDir\.xiaoqi-artifact.json" -Force
Copy-Item -LiteralPath "$restore\active-release.txt" -Destination "$currentDir\.xiaoqi-release" -Force
foreach ($name in 'xiaoqi-genkit-server','xiaoqi-sandbox-runner','xiaoqi-code-sandbox','xiaoqi-sandbox-proxy') {
    docker tag "${name}:restore" "${name}:local"
}
```

Restore the data volumes **only when the failed activation has not served new
data** (typical immediate rollback). For an intentional rollback of a release
that has already served users, keep the current data and restore only images
and config, then verify data.

```powershell
docker run --rm --user 0 --entrypoint sh -v 'xiaoqi-single-server_xiaoqi-data:/data' -v "${restore}\xiaoqi-data:/backup:ro" xiaoqi-genkit-server:restore -c 'find /data -mindepth 1 -maxdepth 1 -exec rm -rf -- {} + && cp -a /backup/. /data/ && chown -R 10001:10001 /data'
docker run --rm --user 0 --entrypoint sh -v 'xiaoqi-single-server_sandbox-results:/data' -v "${restore}\sandbox-results:/backup:ro" xiaoqi-genkit-server:restore -c 'find /data -mindepth 1 -maxdepth 1 -exec rm -rf -- {} + && cp -a /backup/. /data/ && chown -R 0:0 /data'
docker compose -f .\compose.yaml -f .\compose.local.yaml --env-file .\single-server.env up -d --no-build --pull never app sandbox-runner gateway
Set-Location 'C:\Users\20833\Desktop\xiaoqi_app'
powershell -ExecutionPolicy Bypass -File .\xiaoqi_harness\deploy\deploy_current.ps1 -Verify -ExpectedCommit $previousCommit
```

If the gateway image or Caddyfile changed during the failed activation, restore
those too (the gateway image is not part of the release manifest). Re-run the
health and data checks after rollback; do not declare recovery from a single
`docker ps` look.

## Common failure signatures

| Symptom | Likely cause | First checks / action |
| --- | --- | --- |
| Public `HTTP 530` or Cloudflare error `1033` | Cloudflare Tunnel is down (cloudflared/wrapper not running, or network outbound blocked) | `Get-Process cloudflared,wscript`; `tunnel info`; `cloudflared.log` / `watchdog.log`; start the wrapper or restart the tunnel; verify local `18888/health`. If local is 200 the watchdog should recover it within ~2 min. |
| Local `/health` 200 but public health fails | Tunnel/origin path, not the app | Same tunnel checks; check `tunnel info` and `cloudflared.log`; then re-test public. |
| Public and local health fail together | Docker Desktop not running or the local stack is down | `docker info`; `docker compose ... ps`; `docker compose ... logs --tail=200 app sandbox-runner gateway`; start Docker Desktop (sign in) and let `restart: unless-stopped` bring containers back. |
| `/health` 200 but wrong `deployed_release_id` / contract | Stale image/container or manifest mismatch | `deploy_current.ps1 -Verify -ExpectedCommit <active commit>`; compare active manifest, running image IDs and health; if needed roll back. |
| `updates.xiaoqiapp.cn` 530/1033 or 404 | Tunnel down or update files missing/unmounted | Check tunnel; check `D:\Pi-Runtime\updates\latest.json`; check the gateway `D:\Pi-Runtime\updates` mount and Caddyfile. |
| Heavy public 502/503 with `cloudflared` up | Local Caddy/app unhealthy or not yet healthy | `docker compose ... ps`; `curl http://127.0.0.1:18888/health`; gateway/app logs; wait for health or roll back. |
| `lookup region1.v2.argotunnel.com: i/o timeout` in `cloudflared.log` | Transient DNS/network refresh failure | Check physical DNS, current tunnel IPs and `/ready` before restarting. |
| A terminal window flashes every 2 minutes (or every 2 hours) | A scheduled task launches `powershell.exe`/a console program directly; Windows Terminal is the default console host on this build | Inspect actions: `Get-ScheduledTask \| Where-Object { ($_.Actions.Execute -join ' ') -match 'powershell\|pwsh\|cmd' }`. Launch through the hidden wrapper `wscript.exe //B "D:\Cloudflared\run-hidden-powershell.vbs" powershell.exe ...` (the watchdog uses `run-watchdog.vbs`; the two `Xiaoqi ... Cleanup` tasks use `run-hidden-powershell.vbs`). Verified 2026-12-24. |
| Watchdog log says “public health failed AND local origin is unhealthy; not restarting the tunnel” | Local stack is unhealthy | Fix Docker/app first; restarting the tunnel cannot help. |
| After reboot the service/tunnel is down | No auto-logon; Startup and watchdog run only after sign-in; Docker Desktop not started | Sign in, wait for Docker Desktop, confirm containers, then the tunnel wrapper; run `deploy_current.ps1 -Verify -ExpectedCommit <active commit>`. |
| `docker compose down -v` was run | Data volume deleted | Do not do this. Restore from the restore point / migration snapshot; treat as data-loss recovery. |
| `deploy_current.ps1` fails on “clean main” or “origin/main” | Uncommitted/untracked work or unpushed commit | Commit/clean the reviewed work and push to `main` (or `-Push`); do not bypass the check. |

The old Alibaba Cloud ECS shortcut, `aliyun`, Cloud Assistant, `47-76-60-77.sslip.io`
and `/opt/xiaoqi-single-server` are not part of the current workflow. Historical
ECS material remains under `xiaoqi_harness/deploy/legacy/` and historical docs
under `docs/plans/`, `docs/architecture/`, `docs/diagnostics/`.
