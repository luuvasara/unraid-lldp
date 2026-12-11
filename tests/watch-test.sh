#!/bin/bash
# shellcheck disable=SC2016,SC2034  # check texts are evaluated later; variables are read by the sourced rc functions
# tests/watch-test.sh - the neighbour watcher (scripts/watch, include/poll.php, watch_stop of rc.lldpd) with a
# stand-in lldpd, lldpcli and notify. It installs the plugin files at their real paths and writes to /run and
# /boot/config, so it runs ONLY in a throw-away container (as root), never on an Unraid server:
#   docker run --rm -v "$PWD":/src:ro <image with bash, php, procps, util-linux> bash /src/tests/watch-test.sh
# Exits non-zero on a failure, 77 when it cannot run here.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$HERE/../source
PLG=/usr/local/emhttp/plugins/ulldpd
# TEST_AGAIN=1: a further run in the same throw-away container replaces what an earlier run installed
if [ -f /.dockerenv ] && [ "$(id -u)" = 0 ] && [ "${TEST_AGAIN:-0}" = 1 ]; then
    rm -rf "$PLG" /boot/config/plugins /etc/rc.d/rc.lldpd /run/ulldpd-* /run/test-* /run/lldpd.pid
fi
if [ ! -f /.dockerenv ] || [ "$(id -u)" != 0 ] || [ -e "$PLG" ] || [ -e /boot/config/plugins ] || [ -e /etc/rc.d/rc.lldpd ]; then
    echo "SKIP watch-test: needs a throw-away container without the plugin (root)"; exit 77
fi
for t in php setsid timeout pgrep setpriv; do command -v $t >/dev/null || { echo "SKIP watch-test: $t is missing"; exit 77; }; done
fail=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }

mkdir -p "$PLG" /etc/rc.d /boot/config/plugins/ulldpd /usr/local/emhttp/webGui/scripts /usr/sbin
cp -a "$SRC$PLG/." "$PLG/"
cp "$SRC/etc/rc.d/rc.lldpd" /etc/rc.d/rc.lldpd
chmod 755 "$PLG/scripts/watch"
[ -x /usr/bin/php ] || ln -s "$(command -v php)" /usr/bin/php
cp "$(command -v sleep)" /usr/sbin/lldpd                      # "lldpd": a process whose executable is named lldpd
cp "$(command -v sleep)" /run/test-agent
NOTIFIED=/run/test-notified
cat > /usr/local/emhttp/webGui/scripts/notify <<'EON'
#!/bin/bash
echo "$*" >> /run/test-notified
# like a notification agent that keeps running on its own after notify has returned
[ -e /run/test-notify-agent ] && { setsid /run/test-agent 45 >/dev/null 2>&1 </dev/null & }
sleep "$(cat /run/test-notify-sleep)"
EON
cat > /usr/sbin/lldpcli <<'EON'
#!/bin/bash
# five neighbours on five interfaces
printf '{"lldp":{"interface":['
for i in 0 1 2 3 4; do
    [ $i = 0 ] || printf ','
    printf '{"eth%s":{"chassis":{"switch-%s":{"id":{"type":"mac","value":"02:00:00:00:00:0%s"}}},"port":{"id":{"type":"ifname","value":"ge-0/0/%s"},"descr":"port %s"}}}' $i $i $i $i $i
done
printf ']}}\n'
EON
chmod 755 /usr/local/emhttp/webGui/scripts/notify /usr/sbin/lldpcli
printf 'SERVICE="enable"\nNOTIFY="enable"\n' > /boot/config/plugins/ulldpd/ulldpd.cfg
STATE=/run/ulldpd-state.json
# a state that was learned earlier with one other neighbour: the five above count as added
seed() {
    php -r 'require "/usr/local/emhttp/plugins/ulldpd/include/ulldpd_config.php";
        $s = ulldpd_hist_empty(); $t = time() - 3600;
        $e = ulldpd_hist_entry(["if" => "eth9", "name" => "old", "chassis" => "02:00:00:00:00:99", "port" => "p9", "portdescr" => "", "first" => $t, "last" => $t]);
        $s["neighbors"][ulldpd_nkey($e)] = $e; $s["meta"]["seeded"] = true; $s["meta"]["start"] = $t; $s["meta"]["boot_written"] = time();
        exit(ulldpd_state_save_ram($s) ? 0 : 1);' || { echo "FAIL could not write the starting state"; exit 1; }
    rm -f "$NOTIFIED" /run/ulldpd-state.failed; : > "$NOTIFIED"; chmod 666 "$NOTIFIED"
}
fake_lldpd() { # $1 = numeric user and group id to run it as
    [ -n "${LPID:-}" ] && kill "$LPID" 2>/dev/null
    setpriv --reuid "$1" --regid "$1" --clear-groups /usr/sbin/lldpd 600 & LPID=$!
    echo "$LPID" > /run/lldpd.pid
}
# Anchored at the start of the command line: an unanchored pattern also matches any shell whose own
# arguments name these files (the shell that runs this test, for one), and the clean-up would end it.
OURS='^(/bin/bash |bash )?/usr/local/emhttp/plugins/ulldpd/scripts/watch$|^(/usr/bin/)?php -q /usr/local/emhttp/plugins/ulldpd/include/poll\.php( |$)'
alive() { pgrep -f "$OURS" | wc -l; }
trap '[ -n "${LPID:-}" ] && kill "$LPID" 2>/dev/null; pkill -x test-agent 2>/dev/null; pkill -KILL -f "$OURS" 2>/dev/null' EXIT
sed '/^case "\$1" in$/,$d' /etc/rc.d/rc.lldpd > /run/test-rc.sh
# shellcheck disable=SC1091
. /run/test-rc.sh

# 1. a poll announces each change once, and the state is stored before the announcements
echo 0 > /run/test-notify-sleep; fake_lldpd 0; seed
php -q "$PLG/include/poll.php"; rc1=$?
check "first poll: five neighbours announced (got $(wc -l < "$NOTIFIED"), exit $rc1)" '[ "$(wc -l < "$NOTIFIED")" = 5 ] && [ $rc1 = 0 ]'
php -q "$PLG/include/poll.php"
check "second poll: nothing announced again (total $(wc -l < "$NOTIFIED"))" '[ "$(wc -l < "$NOTIFIED")" = 5 ]'

# 2. a state that cannot be stored: nothing is announced (it would be announced again on every poll)
#    as an unprivileged user /run cannot be written, the state file itself can be read
fake_lldpd 65534; seed; chown 65534 "$STATE"; touch /run/ulldpd-state.lock; chmod 666 /run/ulldpd-state.lock
before=$(md5sum < "$STATE")
setpriv --reuid 65534 --regid 65534 --clear-groups php -q "$PLG/include/poll.php" 2>/dev/null; rc1=$?
setpriv --reuid 65534 --regid 65534 --clear-groups php -q "$PLG/include/poll.php" 2>/dev/null; rc2=$?
check "control: the state really could not be stored" '[ "$(md5sum < "$STATE")" = "$before" ]'
check "unstorable state: no announcements in two polls (got $(wc -l < "$NOTIFIED"), exit $rc1 $rc2)" '[ "$(wc -l < "$NOTIFIED")" = 0 ] && [ $rc1 = 1 ] && [ $rc2 = 1 ]'
check "unstorable state: nothing written to the flash" '[ ! -e /boot/config/plugins/ulldpd/history.json ]'
chown root "$STATE"

# 3. the pid file belongs to the watcher that wrote it
fake_lldpd 0; seed; echo 0 > /run/test-notify-sleep
watch_start; w1=$(watch_pid)
check "watcher started (pid ${w1:-none})" '[ -n "$w1" ]'
echo 1 > "$WATCH_PID"                                           # as if a newer watcher had taken over
kill -TERM "$w1"; for _ in $(seq 1 50); do kill -0 "$w1" 2>/dev/null || break; sleep 0.2; done
check "the old watcher is gone" '! kill -0 "$w1" 2>/dev/null'
check "it left the pid file of the newer watcher alone" '[ "$(cat "$WATCH_PID" 2>/dev/null)" = 1 ]'
rm -f "$WATCH_PID"
watch_start; w1=$(watch_pid); kill -TERM "$w1"; for _ in $(seq 1 50); do kill -0 "$w1" 2>/dev/null || break; sleep 0.2; done
check "control: a watcher removes its own pid file" '[ ! -e "$WATCH_PID" ]'

# 4. stop while a poll is waiting on slow notifications (5 x 14 s): nothing of the old watcher is left behind,
#    and a notification agent that is still running does not keep the state locked
seed; echo 14 > /run/test-notify-sleep; touch /run/test-notify-agent
watch_start; w1=$(watch_pid)
for _ in $(seq 1 100); do [ -s "$NOTIFIED" ] && break; sleep 0.2; done
check "the poll is in its first slow notification" '[ "$(wc -l < "$NOTIFIED")" = 1 ]'
t0=$SECONDS; watch_stop 2>/run/test-stop.err; took=$((SECONDS - t0))
left=$(alive)
check "after the stop no watcher or poll is running (left: $left, stop took ${took}s)" '[ "$left" = 0 ]'
check "control: the notification agent is still running" '[ "$(pgrep -x test-agent | wc -l)" -ge 1 ]'
check "the stop wrote and forgot the RAM state (reset ran)" '[ ! -e "$STATE" ]'
check "the stop took less than 40 s" '[ $took -lt 40 ]'
check "no pid file is left" '[ ! -e "$WATCH_PID" ]'
rm -f /run/test-notify-agent; sleep 1; watch_start; w2=$(watch_pid)
sleep 3
check "a watcher started right after is still tracked (pid file names a live watcher)" '[ -n "$w2" ] && [ "$(watch_pid)" = "$w2" ] && [ "$(pgrep -f "^(/bin/bash |bash )?/usr/local/emhttp/plugins/ulldpd/scripts/watch\$" | wc -l)" = 1 ]'
echo 0 > /run/test-notify-sleep; watch_stop 2>/dev/null
exit $fail
