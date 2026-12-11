#!/bin/bash
# shellcheck disable=SC2016,SC2034  # check texts are evaluated later; variables are read by the sourced rc functions
# tests/rc-test.sh - the configuration parser and the lldpd command line of rc.lldpd on example files, on a
# workstation (nothing is started, nothing outside a temp directory is written). Exits non-zero on a failure.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
RC=$HERE/../source/etc/rc.d/rc.lldpd
T=$(mktemp -d) || exit 2
trap 'rm -rf "$T"' EXIT
fail=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }

# the functions only (everything above the action switch), with the cfg file and /sys/class/net in the temp dir
sed '/^case "\$1" in$/,$d' "$RC" > "$T/rc.sh"
grep -q '^lldpd_start()' "$T/rc.sh" || { echo "FAIL could not cut the functions out of rc.lldpd"; exit 1; }
# shellcheck disable=SC1091
. "$T/rc.sh"
CONFIG=$T/ulldpd.cfg
SYSNET=$T/net
mkdir -p "$SYSNET"/{eth0,eth1,eth-backup,bond0,lo}
reset_cfg() {
    PORT_STATUS=() PORT_ID=() PORT_DESCRIPTION=() PORT_SEEN=()
    IFACES="eth*" PORTID_SUBTYPE=default PORTID_LOCAL="" PORTDESCR="" SERVICE=disable
    printf '%s\n' "$@" > "$CONFIG"
    load_config 2> "$T/warn"
}

# 1. per-port keys of an interface with a hyphen in its name (docs/DETAILS.md: names match ^[A-Za-z0-9_.-]{1,15}$)
reset_cfg 'IFACES="eth*"' 'PORT_STATUS_eth-backup="disabled"' 'PORT_ID_eth-backup="uplink-b"' 'PORT_DESCR_eth0_x2e_5="tagged"' 'PORT_STATUS_eth1="rx-only"'
check "per-port key with a hyphen is read (PORT_STATUS_eth-backup)" '[ "${PORT_STATUS[eth-backup]:-}" = disabled ]'
check "per-port ID with a hyphen is read" '[ "${PORT_ID[eth-backup]:-}" = uplink-b ]'
check "control: a key without a hyphen is read" '[ "${PORT_STATUS[eth1]:-}" = rx-only ]'
check "control: _x2e_ still means a dot" '[ "${PORT_DESCRIPTION[eth0.5]:-}" = tagged ]'
out=$(write_port_conf)
check "the hyphenated port gets its status line" 'grep -qx "configure ports eth-backup lldp status disabled" <<<"$out"'
reset_cfg 'SERVICE-X="enable"' 'SER-VICE="enable"' 'PORT_STATUS_-eth0="disabled"' 'PORT_STATUS_eth0;x="disabled"'
check "a hyphen does not make an unknown key a known one" '[ "$SERVICE" = disable ] && [ "${#PORT_STATUS[@]}" = 0 ]'

# 2. a plain global description survives a local port ID (lldpd drops the description when the ID is set)
reset_cfg 'PORTID_SUBTYPE="local"' 'PORTID_LOCAL="server-%i"' 'PORTDESCR="Server uplink"'
out=$(write_port_conf)
check "global local port ID: the ID line is written" 'grep -qx "configure ports eth0 lldp portidsubtype local \"server-eth0\"" <<<"$out"'
check "global local port ID: the plain description is written again for the port" 'grep -qx "configure ports eth0 lldp portdescription \"Server uplink\"" <<<"$out"'
check "the description comes after the ID" '[ "$(grep -n "ports eth0 lldp portdescription" <<<"$out" | cut -d: -f1)" -gt "$(grep -n "ports eth0 lldp portidsubtype" <<<"$out" | cut -d: -f1)" ]'
reset_cfg 'PORT_ID_eth1="core-7"' 'PORTDESCR="Server uplink"'
out=$(write_port_conf)
check "per-port ID override: the plain description is written again for that port" 'grep -qx "configure ports eth1 lldp portdescription \"Server uplink\"" <<<"$out"'
check "control: a port without an ID needs no line of its own" '! grep -q "configure ports eth0 lldp portdescription" <<<"$out" && grep -qx "configure lldp portdescription \"Server uplink\"" <<<"$out"'
reset_cfg 'PORT_ID_eth1="core-7"' 'PORT_DESCR_eth1="Rack 3"' 'PORTDESCR="Server uplink"'
out=$(write_port_conf)
check "control: an explicit port description wins" 'grep -qx "configure ports eth1 lldp portdescription \"Rack 3\"" <<<"$out" && ! grep -q "ports eth1 lldp portdescription \"Server uplink\"" <<<"$out"'
reset_cfg 'PORTDESCR="Unraid %i"'
out=$(write_port_conf)
check "control: a template description is written per port" 'grep -qx "configure ports eth0 lldp portdescription \"Unraid eth0\"" <<<"$out"'

# 3. the pattern handed to lldpd: lldpd allows nothing that no positive pattern allows, the plugin shows
#    "everything else" for a list of exclusions (tests/live-test.sh asks the real lldpd)
check "exclusions only get *, in front" '[ "$(lldpd_iface_arg "!eth2")" = "*,!eth2" ]'
check "two exclusions" '[ "$(lldpd_iface_arg "!eth2,!bond*")" = "*,!eth2,!bond*" ]'
check "a forced interface alone counts as exclusions only" '[ "$(lldpd_iface_arg "!!eth0")" = "*,!!eth0" ]'
check "control: a positive pattern is passed unchanged" '[ "$(lldpd_iface_arg "eth*")" = "eth*" ] && [ "$(lldpd_iface_arg "eth*,!eth2")" = "eth*,!eth2" ] && [ "$(lldpd_iface_arg "!eth2,eth*")" = "!eth2,eth*" ]'
# the service start hands the normalised pattern to lldpd (a stand-in that records its arguments and refuses to start)
printf '#!/bin/bash\nprintf "%%s\\n" "$@" > "%s/args"\nexit 3\n' "$T" > "$T/lldpd"; chmod 755 "$T/lldpd"
LLDPD=$T/lldpd LLDPD_CONFD=$T/lldpd.d GENERATED_CONF=$T/lldpd.d/ulldpd.conf CUSTOM_SRC=$T/none CUSTOM_DST=$T/lldpd.d/zz.conf
CHROOTDIR=$T/chroot PIDFILE=$T/lldpd.pid
start_args() { printf 'IFACES="%s"\n' "$1" > "$CONFIG"; IFACES="eth*"; rm -f "$T/args"; lldpd_start >/dev/null 2>&1; tr '\n' ' ' < "$T/args"; }
got=$(start_args '!eth2')
check "start with IFACES=!eth2 runs lldpd -I *,!eth2 (got: $got)" '[[ " $got" == *" -I *,!eth2 "* ]]'
got=$(start_args 'eth*,!eth2')
check "control: start with IFACES=eth*,!eth2 runs lldpd -I eth*,!eth2 (got: $got)" '[[ " $got" == *" -I eth*,!eth2 "* ]]'
# the same answer from the plugin's own matcher for the original and the normalised list
same=1
for pat in '!eth2' '!eth1' '!eth*' '!!eth0' '!eth*,!!eth0' 'eth*' 'eth*,!eth1' '!eth1,eth*' 'bond0' '*,!eth-backup'; do
    for n in eth0 eth1 eth-backup bond0 lo; do
        a=0; iface_selected "$n" "$pat" || a=1
        b=0; iface_selected "$n" "$(lldpd_iface_arg "$pat")" || b=1
        [ $a = $b ] || { same=0; echo "     differs: $n with $pat"; }
    done
done
check "the normalised pattern selects what the plugin shows as selected (10 patterns x 5 names)" '[ $same = 1 ]'

exit $fail
