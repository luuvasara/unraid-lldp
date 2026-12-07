# Changelog

Copied by the build from the <CHANGES> block of plugin/ulldpd.plg; edit the .plg, not this file.

## 2026.12.07a
- This version continues LLDP for UNRAID by desertwitch and its fork by davidcoulson. The plugin name and settings folder stay the same, so an installed copy updates in place and keeps its settings.
- Security: lldpd updated from 1.0.22 to 1.0.23. It fixes an out-of-bounds read in liblldpctl when a neighbour sends a chassis or port ID of the address type (lldpcli, and so the settings page, is affected) and one when interface descriptions are updated.
- lldpd keeps running with privilege separation (user _lldpd, chroot /run/lldpd), as in the davidcoulson fork.
- New About tab with the version and the latest changes. An install or update shows what changed in a box.
- Updates and support now come from github.com/luuvasara/unraid-lldp.

Earlier versions, by the original authors: the <CHANGES> block of plugin/ulldpd.plg.
