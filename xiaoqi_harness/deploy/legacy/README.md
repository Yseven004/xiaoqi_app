# Retired: Alibaba Cloud ECS deployment

This folder keeps the retired Alibaba Cloud ECS + Cloud Assistant controller
(`deploy_current.ps1`) and its tests for historical reference only. It is not
the current production deployment path.

Current production runs on the local Windows host (`D:\Pi-Runtime`) with
Docker Desktop Compose and a Cloudflare Tunnel. Use `../deploy_current.ps1` and
[`docs/engineering/local-runtime.md`](../../../docs/engineering/local-runtime.md).

Do not run the script in this folder: it targets the old ECS instance and
`/opt/xiaoqi-single-server`. The old instance is no longer used for production.

The scripts it uploaded are still in the parent folder because they remain part
of the artifact format, CI checks, or data verification:

- `release_manager.sh`, `run_release_job.sh` — old Linux remote activation; kept
  for the automatic-rollback/data-verification rules and CI syntax checks.
- `release_artifact.py` — artifact pack/unpack validation; still used by CI and
  the local prepare entry.
- `verify_store.py` — data manifest/compare tool; still used by local checks.
- `verify_api_restart.py`, `verify_runner_restart.py`, `test_release_manager.py`
  — old remote verification tests, retained with the helpers.

The companion Linux release manager is not used locally: the local runtime has
no scripted switch/rollback yet. See `docs/engineering/release.md` for what is
automated and what stays manual.

The old tests in this folder can still be run directly
(`pwsh -File test_public_health.ps1`, `pwsh -File test_deploy_controller.ps1`)
to keep the archived controller's behavior documented; CI runs the new local
tests in the parent folder.
