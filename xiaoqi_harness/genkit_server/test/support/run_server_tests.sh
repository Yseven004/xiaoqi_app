#!/usr/bin/env bash
# Called from genkit_server; arguments are passed through unchanged to dart test.
set -euo pipefail
# Never inherit a helper binary from an unrelated invocation.
unset XIAOQI_TEST_FIXTURE_EXECUTABLE
# Both native plugin suites must run in the release container. Its Node
# executable is installed under /usr/local/bin, unlike most distro packages.
XIAOQI_TEST_NODE="$(node -p process.execPath)"
test -x "$XIAOQI_TEST_NODE"
test -x /bin/bash
export XIAOQI_TEST_NODE
if [[ "${XIAOQI_TEST_COMPILE_FIXTURES:-1}" == 0 ]]; then
  exec dart test "$@"
fi
use_compiled=0
explicit_suites=0
for arg in "$@"; do
  case "$arg" in
    test/capability_runtime_test.dart|test/plugin_agent_runtime_test.dart|test/book_search_agent_test.dart|test/attachment_agent_runtime_test.dart|test/stream_runtime_test.dart) use_compiled=1 ;;
  esac
  case "$arg" in
    test/*_test.dart) explicit_suites=1 ;;
  esac
done
if (( explicit_suites && ! use_compiled )); then
  exec dart test "$@"
fi
scratch="$(mktemp -d "${TMPDIR:-/tmp}/xiaoqi-dart-test.XXXXXXXX")"
trap 'rm -rf -- "$scratch"' EXIT
dart build cli --target test/support/compiled_runtime_main.dart --output "$scratch"
export XIAOQI_TEST_FIXTURE_EXECUTABLE="$scratch/bundle/bin/compiled_runtime_main"
test -x "$XIAOQI_TEST_FIXTURE_EXECUTABLE"
dart test "$@"
