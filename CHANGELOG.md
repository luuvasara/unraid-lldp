# Changelog

Copied by the build from the <CHANGES> block of plugin/ulldpd.plg; edit the .plg, not this file.

## 2026.12.21a
- fix: the Dashboard tile and the settings page now update while open, and Clear history and saving the custom configuration work. Every one of these requests was refused with HTTP 403: Unraid had already checked and removed the security token, and the plugin then checked it a second time and found none.

## 2026.12.11a
- fix: an interface pattern that only excludes (for example "!eth2") is now also handed to lldpd so that it uses all other interfaces. Before, the Ports table showed them as selected, but lldpd used none.
- fix: a plain port description (without %i) is kept on ports that get a local port ID.
- fix: per-port settings of interfaces with a hyphen in the name (for example shim-br0) are no longer ignored.
- fix: the neighbor state is stored again when many neighbors have long or non-English names. Before, it could not be stored and the same changes could be notified again every few seconds.
- fix: stopping the service ends a neighbor watcher that is still busy sending notifications, so a restart does not leave a second watcher behind.
- fix: link speed is read from 2.5G, 5G and 10G media names (2p5GigT, 5GigT, 10GigBaseSR), so a speed mismatch is shown for them too.
- fix: a neighbor's max frame size that is too small for full frames of the local MTU (for example 9000 with MTU 9000) is pointed out.
- fix: the browser checks the Local Port ID Text and Port Description fields again while typing.

## 2026.12.07a
- This version continues LLDP for UNRAID by desertwitch and its fork by davidcoulson. The plugin name and settings folder stay the same, so an installed copy updates in place and keeps its settings.
- Security: lldpd updated from 1.0.22 to 1.0.23. It fixes an out-of-bounds read in liblldpctl when a neighbour sends a chassis or port ID of the address type (lldpcli, and so the settings page, is affected) and one when interface descriptions are updated.
- lldpd keeps running with privilege separation (user _lldpd, chroot /run/lldpd), as in the davidcoulson fork.
- New About tab with the version and the latest changes. An install or update shows what changed in a box.
- Updates and support now come from github.com/luuvasara/unraid-lldp.

Earlier versions, by the original authors: the <CHANGES> block of plugin/ulldpd.plg.
