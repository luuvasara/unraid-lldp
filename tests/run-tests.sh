#!/bin/bash
# tests/run-tests.sh - all tests. rc-test, php-test and pattern-test run anywhere (bash, php, node >= 20);
# watch-test and live-test need a throw-away container and are reported as skipped elsewhere
# (REQUIRE_ALL=1 turns a skip into a failure).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2
rc=0; skipped=0
run() {
    echo "== $*"
    "$@"; local r=$?
    if [ $r = 77 ]; then skipped=$((skipped + 1)); [ "${REQUIRE_ALL:-0}" = 1 ] && rc=1
    elif [ $r != 0 ]; then rc=1; fi
}
run bash tests/rc-test.sh
run php tests/php-test.php
run node tests/pattern-test.js
run bash tests/live-test.sh
run bash tests/watch-test.sh
echo "== result: $([ $rc = 0 ] && echo PASS || echo FAIL), $skipped skipped"
exit $rc
