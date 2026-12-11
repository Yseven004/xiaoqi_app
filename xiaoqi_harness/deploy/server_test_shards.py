"""Partition the existing server tests into independent GitHub Actions jobs."""

import json
from pathlib import Path
import re
import subprocess

SERVER = "xiaoqi_harness/genkit_server"
TEST_PATH = re.compile(r"test/(?:[A-Za-z0-9_./-]+/)?[A-Za-z0-9_-]+_test\.dart")
SLOW = {
    "capability-runtime": "test/capability_runtime_test.dart",
    "plugin-agent-runtime": "test/plugin_agent_runtime_test.dart",
}


def build_matrix(tracked, selected=None):
    available = set(tracked)
    # A selected test may have been removed/renamed. Fall back to the full
    # suite instead of silently shrinking coverage or passing a missing path.
    candidates = set(selected) if selected is not None else available
    if not candidates or not candidates <= available:
        candidates = available
    if not candidates or any(
        not TEST_PATH.fullmatch(path) or ".." in Path(path).parts
        for path in candidates
    ):
        raise ValueError("Expected at least one safe, tracked Dart test path")

    suites = {
        name: [path] for name, path in SLOW.items() if path in candidates
    }
    core = sorted(candidates.difference(SLOW.values()))
    # Keep analysis and the Python conversion regression in exactly one job,
    # even if the selected test set consists exclusively of the slow files.
    if core:
        suites = {"core": core, **suites}
    return {"include": [
        {
            "name": name,
            "target": "tests" if index == 0 else "tests-dart-only",
            "args": "--concurrency=1 " + " ".join(paths),
        }
        for index, (name, paths) in enumerate(suites.items())
    ]}


def plan_matrix(selected=None):
    prefix = SERVER + "/"
    raw = subprocess.check_output(["git", "ls-files", "-z", "--", prefix + "test"])
    tracked = [
        path.removeprefix(prefix)
        for path in raw.decode().split("\0") if path.endswith("_test.dart")
    ]
    return json.dumps(build_matrix(tracked, selected), separators=(",", ":"))
