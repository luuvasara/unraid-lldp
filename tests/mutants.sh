#!/bin/bash
# shellcheck disable=SC2016,SC2034  # check texts are evaluated later; variables are read by the sourced rc functions
# tests/mutants.sh - takes each fix out again, one at a time, in a copy of the tree and runs the test that
# guards it: the test has to fail. A mutant that passes means the test does not check that fix.
#   bash tests/mutants.sh            the ones that run anywhere (rc-test, php-test, pattern-test)
#   bash tests/mutants.sh container  also those of watch-test and live-test (throw-away container, NET_ADMIN)
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
MODE=${1:-}
T=$(mktemp -d) || exit 2
trap 'rm -rf "$T"' EXIT
P=source/usr/local/emhttp/plugins/ulldpd
killed=0; survived=0; broken=0
# mutant <name> <file> <fixed text> <text without the fix> <test command...>
mutant() {
    local name="$1" file="$2" from="$3" to="$4"; shift 4
    rm -rf "$T/m"; mkdir "$T/m"
    cp -a "$ROOT/source" "$ROOT/tests" "$T/m/"; [ -d "$ROOT/packages" ] && ln -s "$ROOT/packages" "$T/m/packages"
    if ! FROM="$from" TO="$to" php -r '$f = $argv[1]; $s = file_get_contents($f); if (substr_count($s, getenv("FROM")) !== 1) exit(1);
            file_put_contents($f, str_replace(getenv("FROM"), getenv("TO"), $s));' "$T/m/$file"; then
        echo "BROKEN   $name: the text to change was not found exactly once in $file"; broken=$((broken + 1)); return
    fi
    ( cd "$T/m" && TEST_AGAIN=1 "$@" ) > "$T/out" 2>&1; local r=$?
    if [ $r = 0 ] || [ $r = 77 ]; then echo "SURVIVED $name (exit $r)"; survived=$((survived + 1))
    else echo "killed   $name ($(grep -c '^FAIL' "$T/out") failing checks: $(grep -m1 '^FAIL' "$T/out" | cut -c6-90))"; killed=$((killed + 1)); fi
}
mutant "cfg key with a hyphen (rc.lldpd)" source/etc/rc.d/rc.lldpd '([A-Za-z0-9_-]+)[[:space:]]*=' '([A-Za-z0-9_]+)[[:space:]]*=' bash tests/rc-test.sh
mutant "cfg key with a hyphen (PHP)" $P/include/ulldpd_config.php '([A-Za-z0-9_-]+)\s*=' '([A-Za-z0-9_]+)\s*=' php tests/php-test.php
mutant "description after a local port ID" source/etc/rc.d/rc.lldpd '|| [ -n "$id" ]; }' '|| false; }' bash tests/rc-test.sh
mutant "exclusions-only pattern: start uses the raw pattern" source/etc/rc.d/rc.lldpd 'args+=(-I "$(lldpd_iface_arg "$IFACES")")' 'args+=(-I "$IFACES")' bash tests/rc-test.sh
mutant "exclusions-only pattern: no * in front" source/etc/rc.d/rc.lldpd "printf '*,%s\\n' \"\$patterns\"" "printf '%s\\n' \"\$patterns\"" bash tests/rc-test.sh
mutant "pattern attribute: bare parentheses" $P/ULLDPDsettings.page '\/\(\)+@%=~*\[\]\-]{0,64}' '\/()+@%=~*\[\]\-]{0,64}' node tests/pattern-test.js
mutant "state size: \\u escapes" $P/include/ulldpd_history.php 'JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE | JSON_INVALID_UTF8_SUBSTITUTE);' 'JSON_UNESCAPED_SLASHES | JSON_INVALID_UTF8_SUBSTITUTE);' php tests/php-test.php
mutant "state size: 64 KiB limit" $P/include/ulldpd_history.php 'ULLDPD_HIST_MAXFILE  = 262144;' 'ULLDPD_HIST_MAXFILE  = 65536;' php tests/php-test.php
mutant "max frame size: no full-frame check" $P/include/ulldpd_ports.php "} elseif ((int)\$d['mfs'] < \$l['mtu'] + ULLDPD_FRAME_OVERHEAD) {" '} elseif (false) {' php tests/php-test.php
mutant "MAU speed: only <n>[G]base" $P/include/ulldpd_ports.php '(G(?:ig)?)?(?:base|T(?![A-Za-z0-9]))' '(G)?(?:base)' php tests/php-test.php
mutant "notification text: dash after a space" $P/include/ulldpd_history.php "rtrim(ltrim((string)\$s, '- '))" "trim(ltrim((string)\$s, '-'))" php tests/php-test.php
if [ "$MODE" = container ]; then
    mutant "description after a local port ID (real lldpd)" source/etc/rc.d/rc.lldpd '|| [ -n "$id" ]; }' '|| false; }' bash tests/live-test.sh
    mutant "exclusions-only pattern (real lldpd)" source/etc/rc.d/rc.lldpd "printf '*,%s\\n' \"\$patterns\"" "printf '%s\\n' \"\$patterns\"" bash tests/live-test.sh
    mutant "poll: announces although the state is not stored" $P/include/poll.php 'if (!$stored) {' 'if (false) {' bash tests/watch-test.sh
    mutant "watcher removes any pid file" $P/scripts/watch '[ "$(head -n1 "$PIDFILE" 2>/dev/null)" == "$$" ] && rm -f "$PIDFILE"' 'rm -f "$PIDFILE"' bash tests/watch-test.sh
    mutant "stop does not end a watcher that is still busy" source/etc/rc.d/rc.lldpd 'if kill -0 "$pid" 2>/dev/null && [ "$(watch_pid)" == "$pid" ]; then' 'if false; then' bash tests/watch-test.sh
    mutant "lock inherited by what the poll starts" $P/include/ulldpd_history.php "fopen('/run/ulldpd-state.lock', 'ce')" "fopen('/run/ulldpd-state.lock', 'c')" bash tests/watch-test.sh
    mutant "stop ends the watcher but not its poll" source/etc/rc.d/rc.lldpd 'if [ "$(proc_pgrp "$pid")" == "$pid" ]; then' 'if false; then' bash tests/watch-test.sh
fi
echo "== mutants: $killed killed, $survived survived, $broken broken"
[ $survived = 0 ] && [ $broken = 0 ]
