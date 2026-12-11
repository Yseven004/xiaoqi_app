"""Exercise CI probe scheduling and failures without Docker or credentials."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "xiaoqi_harness/deploy/run_stdio_gate.sh"
DOCKER = r"""#!/bin/bash
printf 'docker %s\n' "$*" >> "$TRACE"
case "$*" in
  *"--combined-build")
    touch "$FIXTURE/combined-started"
    for i in {1..250}; do
      if [[ -e "$FIXTURE/core-ran" ]]; then exit "$COMBINED_STATUS"; fi
      sleep 0.01
    done
    exit 12;;
  *"--core")
    for i in {1..250}; do
      if [[ -e "$FIXTURE/combined-started" ]]; then
        touch "$FIXTURE/core-ran"
        exit "$CORE_STATUS"
      fi
      sleep 0.01
    done
    exit 13;;
esac
"""
PYTHON = r"""#!/bin/bash
if [[ "$1" = "-c" ]]; then echo fixture-token; exit; fi
printf 'fixture %s\n' "$*" >> "$TRACE"
"""


class StdioOrchestrationTests(unittest.TestCase):
    def run_gate(self, combined=0, core=0):
        with tempfile.TemporaryDirectory() as scratch:
            root = Path(scratch)
            for name, code in (("docker", DOCKER), ("python3", PYTHON)):
                tool = root / name
                tool.write_text(code)
                tool.chmod(0o700)
            trace = root / "trace"
            result = subprocess.run(
                ["bash", str(SCRIPT)], cwd=ROOT,
                env={**os.environ, "PATH": f"{root}:{os.environ['PATH']}",
                     "TRACE": str(trace), "FIXTURE": scratch,
                     "COMBINED_STATUS": str(combined), "CORE_STATUS": str(core)},
                capture_output=True, text=True, timeout=12,
            )
            return result, trace.read_text()

    def test_long_probes_overlap_without_sharing_runner_state(self):
        result, trace = self.run_gate()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("SANDBOX_RESOURCES_CLEAN", result.stdout)
        for name in ("combined", "gate"):
            self.assertIn(f"--volume xiaoqi-stdio-{name}-results:", trace)
        self.assertIn("XIAOQI_SANDBOX_OWNER_LABEL=com.xiaoqi.ci-stdio-combined", trace)
        self.assertIn("XIAOQI_SANDBOX_OWNER_LABEL=com.xiaoqi.ci-stdio-sandbox", trace)
        self.assertIn("verify_runner_restart.py xiaoqi-stdio-gate-runner", trace)
        self.assertIn("verify_api_restart.py xiaoqi-stdio-gate-runner", trace)

    def test_no_success_when_either_probe_fails(self):
        for combined, core in ((17, 0), (0, 18)):
            with self.subTest(combined=combined, core=core):
                result, trace = self.run_gate(combined, core)
                self.assertEqual(result.returncode, combined or core, result.stderr)
                self.assertNotIn("SANDBOX_RESOURCES_CLEAN", result.stdout)
                self.assertIn("docker rm -f", trace)
                self.assertIn("docker network rm xiaoqi-stdio-gate xiaoqi-stdio-combined", trace)


if __name__ == "__main__":
    unittest.main()
