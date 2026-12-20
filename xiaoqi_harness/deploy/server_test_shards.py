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

# A change in one entry point can break a different interrupt consumer.
# Keep these checks even in a focused release. A missing check is a failure.
TOOL_CHAIN_TESTS = frozenset({
    "test/account_profile_api_test.dart",
    "test/agent_runtime_test.dart",
    "test/agent_tool_protocol_test.dart",
    "test/agent_capability_chat_api_test.dart",
    "test/book_search_agent_test.dart",
    "test/capability_scope_test.dart",
    "test/selected_skills_test.dart",
    "test/turn_scope_test.dart",
    "test/remote_agent_api_test.dart",
    "test/public_agent_transport_test.dart",
    "test/plugin_agent_session_test.dart",
    "test/plugin_agent_runtime_test.dart",
    "test/plugin_command_context_test.dart",
    "test/plugin_hook_condition_test.dart",
    "test/plugin_hook_middleware_test.dart",
    "test/network_call_authorization_test.dart",
    "test/network_resume_test.dart",
    "test/tool_access_policy_test.dart",
    "test/tool_execution_reconciliation_test.dart",
    "test/mcp_generic_authorization_test.dart",
    "test/mcp_app_api_test.dart",
    "test/mcp_app_action_runtime_test.dart",
    "test/mcp_rpc_journal_test.dart",
    "test/skill_tool_recovery_middleware_test.dart",
})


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


def release_matrix(tracked, selected=None):
    available = set(tracked)
    missing = TOOL_CHAIN_TESTS - available
    if missing:
        raise ValueError("Missing required tool tests: " + ", ".join(sorted(missing)))
    candidates = set(selected or ())
    if candidates:
        candidates.update(TOOL_CHAIN_TESTS)
    return build_matrix(available, candidates)


def plan_matrix(selected=None):
    prefix = SERVER + "/"
    raw = subprocess.check_output(["git", "ls-files", "-z", "--", prefix + "test"])
    tracked = [
        path.removeprefix(prefix)
        for path in raw.decode().split("\0") if path.endswith("_test.dart")
    ]
    return json.dumps(release_matrix(tracked, selected), separators=(",", ":"))
