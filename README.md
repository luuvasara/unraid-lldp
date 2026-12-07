# LLDP for Unraid

Runs [lldpd](https://github.com/lldpd/lldpd) on Unraid, so the server and its switches see each other: which switch
and port each network interface is plugged into, and the server on the switch.

This is a fork. It continues [LLDP for UNRAID by desertwitch](https://github.com/desertwitch/LLDP-unRAID), which is no
longer maintained, and the fork by [davidcoulson](https://github.com/davidcoulson/LLDP-unRAID), whose work is most of
what is here. The plugin name and settings folder are the same, so an installed copy of either updates in place and
keeps its settings.

## What this fork changes

- lldpd 1.0.23, which fixes an out-of-bounds read in liblldpctl for a chassis or port ID of the address type (lldpcli
  and so the settings page are affected) and one when interface descriptions are updated. lldpd keeps running with
  privilege separation (user `_lldpd`, chroot `/run/lldpd`).
- An About tab with the version and the latest changes; an install or update shows what changed.
- Updates and support from this repository.

## Install

Plugins, Install Plugin, and paste:

```
https://raw.githubusercontent.com/luuvasara/unraid-lldp/main/plugin/ulldpd.plg
```

Then Settings, Network Services, LLDP: set Start LLDP Service to Yes and press Apply. Needs Unraid 6.12 or newer.

![LLDP settings](docs/screenshots/settings.png)

## What you get

- A table of neighbours (switch name, port, VLANs) on the settings page and as a Dashboard tile.
- LLDP on, off, listen-only or send-only for each port, and the port ID and description the switch sees.
- Mismatches in frame size or link speed between switch and server are pointed out; bond and LACP state is shown.
- Optional Unraid notifications when a neighbour appears, disappears or changes, and a short history.
- CDP, FDP, SONMP and EDP for switches that do not speak LLDP.

Every setting, the notifications, what lldpd cannot do and how it is built: [docs/DETAILS.md](docs/DETAILS.md).
This fork's changes are in [CHANGELOG.md](CHANGELOG.md); earlier ones in the `<CHANGES>` block of
[plugin/ulldpd.plg](plugin/ulldpd.plg).

## Support

Questions, bugs and ideas: [GitHub issues](https://github.com/luuvasara/unraid-lldp/issues).

## Licence

GPL-2.0, see [LICENSE](LICENSE), as the original. lldpd is by Vincent Bernat and contributors, ISC licence; its source
is at https://github.com/lldpd/lldpd.
