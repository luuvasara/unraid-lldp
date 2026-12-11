#!/bin/bash
# shellcheck disable=SC2016,SC2034  # check texts are evaluated later; variables are read by the sourced rc functions
# tests/live-test.sh - asks the real lldpd of packages/ what rc.lldpd assumes about it: which interfaces an
# interface pattern selects, and what happens to the port description when a local port ID is set.
# It installs the lldpd package into / and creates veth interfaces, so it runs ONLY in a throw-away container:
#   docker run --rm --cap-add NET_ADMIN -v "$PWD":/src:ro <image with bash, iproute2, xz> bash /src/tests/live-test.sh
# Exits non-zero on a failure, 77 when it cannot run here.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
PKG=$(find "$HERE/../packages" -maxdepth 1 -name 'lldpd-*-x86_64-*.txz' | sort | head -n1)
# TEST_AGAIN=1: a further run in the same throw-away container replaces what an earlier run left
if [ -f /.dockerenv ] && [ "$(id -u)" = 0 ] && [ "${TEST_AGAIN:-0}" = 1 ]; then
    [ -r /run/lldpd.pid ] && kill "$(cat /run/lldpd.pid)" 2>/dev/null
    ip link del lt1 2>/dev/null; ip link del lt2 2>/dev/null
    rm -f /usr/sbin/lldpd /usr/sbin/lldpcli /run/lldpd.pid /run/lldpd.socket /etc/lldpd.d/ulldpd.conf
fi
if [ ! -f /.dockerenv ] || [ "$(id -u)" != 0 ] || [ -e /usr/sbin/lldpd ] || [ -z "$PKG" ]; then
    echo "SKIP live-test: needs a throw-away container without lldpd (root)"; exit 77
fi
ip link add lt1 type veth peer name lp1 2>/dev/null || { echo "SKIP live-test: cannot create interfaces (needs NET_ADMIN)"; exit 77; }
ip link add lt2 type veth peer name lp2
for n in lt1 lp1 lt2 lp2; do ip link set "$n" up; done
fail=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }

tar xJf "$PKG" -C / --exclude=install || { echo "FAIL cannot unpack $PKG"; exit 1; }
ln -sf liblldpctl.so.4.10.0 /usr/lib64/liblldpctl.so.4
echo /usr/lib64 > /etc/ld.so.conf.d/lldpd-test.conf; ldconfig
getent group _lldpd >/dev/null || groupadd -r _lldpd
getent passwd _lldpd >/dev/null || useradd -r -g _lldpd -d /run/lldpd -s /bin/false _lldpd
mkdir -p /run/lldpd /etc/lldpd.d
echo "     $(/usr/sbin/lldpd -v) from ${PKG##*/}"

sed '/^case "\$1" in$/,$d' "$HERE/../source/etc/rc.d/rc.lldpd" > /run/test-rc.sh
# shellcheck disable=SC1091
. /run/test-rc.sh
stop_lldpd() { [ -r /run/lldpd.pid ] && kill "$(cat /run/lldpd.pid)" 2>/dev/null; for _ in $(seq 1 30); do [ -S /run/lldpd.socket ] || break; sleep 0.1; done; rm -f /run/lldpd.pid /run/lldpd.socket; }
trap stop_lldpd EXIT
# interfaces lldpd uses when started with -I "$1" (sorted, space separated)
used_by_lldpd() {
    stop_lldpd
    /usr/sbin/lldpd -I "$1" || { echo "lldpd-failed"; return; }
    for _ in $(seq 1 50); do [ -S /run/lldpd.socket ] && break; sleep 0.1; done
    sleep 1
    /usr/sbin/lldpcli -f keyvalue show interfaces | sed -n 's/^lldp\.\([^.]*\)\.status=.*/\1/p' | sort -u | tr '\n' ' '
}
all=$(used_by_lldpd '*')
check "control: with * lldpd uses the test interfaces ($all)" '[[ " $all " == *" lt1 "* && " $all " == *" lt2 "* && " $all " == *" lp1 "* ]]'
raw=$(used_by_lldpd '!lt2')
echo "     lldpd -I '!lt2' uses: '${raw}' (a list of exclusions alone selects nothing in lldpd)"
for pat in '!lt2' '!lt2,!lp*' '!!lt1' 'lt*' 'lt*,!lt2' '!lt2,lt*' 'lp1'; do
    want=""
    for n in $all; do iface_selected "$n" "$pat" && want+="$n "; done
    got=$(used_by_lldpd "$(lldpd_iface_arg "$pat")")
    check "pattern $pat: lldpd uses what the plugin shows as selected ('$got')" '[ -n "$want" ] && [ "$got" = "$want" ]'
done

# a plain global port description with a local port ID: what lldpd advertises on lt1
stop_lldpd
SYSNET=/sys/class/net; CONFIG=/run/test.cfg
printf 'IFACES="lt*"\nPORTID_SUBTYPE="local"\nPORTID_LOCAL="srv-%%i"\nPORTDESCR="Server uplink"\n' > "$CONFIG"
load_config
write_port_conf > /etc/lldpd.d/ulldpd.conf
/usr/sbin/lldpd -I "$(lldpd_iface_arg "$IFACES")" || echo "FAIL lldpd did not start"
for _ in $(seq 1 50); do [ -S /run/lldpd.socket ] && break; sleep 0.1; done
sleep 3
out=$(/usr/sbin/lldpcli -f keyvalue show interfaces details)
id=$(sed -n 's/^lldp\.lt1\.port\.local=//p' <<<"$out"); descr=$(sed -n 's/^lldp\.lt1\.port\.descr=//p' <<<"$out")
check "control: lt1 advertises the local port ID (got '$id')" '[ "$id" = srv-lt1 ]'
check "lt1 advertises the configured description next to it (got '$descr')" '[ "$descr" = "Server uplink" ]'
exit $fail
