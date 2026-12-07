#!/bin/bash
#
# Package source/ as the ulldpd plugin txz (archive/ulldpd-<VERSION>-x86_64-1.txz), write its .md5 / .sha256 files and
# put the name and checksums of both packages into plugin/ulldpd.plg. Run on a workstation, never on a server.
#
# Usage: build/build-plugin.sh            (the version is the .plg's &version;)
#
# Adds to the package: the About tab (build/about.page.in), the release notes (kit/changes.txt, from the .plg's
# <CHANGES>), the kit's About and install-message scripts, and LICENSE. Writes CHANGELOG.md from <CHANGES>.
# Directory modes are forced to 755 and the archive root is checked: a Slackware package extracts ./ over /.
#
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
PLG="$ROOT/plugin/ulldpd.plg"
VERSION=$(sed -n 's/^<!ENTITY version *"\([^"]*\)">.*/\1/p' "$PLG")
[[ $VERSION =~ ^[0-9]{4}\.[0-9]{2}\.[0-9]{2}[a-z]?$ ]] || { echo "FATAL: version $VERSION is not YYYY.MM.DD[a-z]"; exit 1; }
OUT="$ROOT/archive"
PKG="ulldpd-${VERSION}-x86_64-1.txz"
P=usr/local/emhttp/plugins/ulldpd
LLDPD=$(sed -n 's/^<!ENTITY lldpdNAME *"\([^"]*\)">.*/\1/p' "$PLG")
[ -s "$ROOT/packages/$LLDPD.txz" ] || { echo "FATAL: packages/$LLDPD.txz missing (build/build-lldpd.sh)"; exit 1; }

# the release notes: "###<version>" and "- item" lines only
CHANGES=$("$ROOT/kit/bin/changes-from-plg.sh" "$PLG" | grep -E '^(###[0-9]|- )')
TOP=$(sed -n '1s/^###//p' <<<"$CHANGES")
[ "$TOP" = "$VERSION" ] || { echo "FATAL: <CHANGES> starts with $TOP, not $VERSION"; exit 1; }
if LC_ALL=C grep -nP '[^\x00-\x7F]' <<<"$CHANGES"; then echo "FATAL: <CHANGES> must be ASCII (install output)"; exit 1; fi

ST=$(mktemp -d "$ROOT/.build.XXXXXX"); trap 'rm -rf "$ST"' EXIT
chmod 755 "$ST"
UNTRACKED=$(git -C "$ROOT" ls-files --others --exclude-standard -- source)
[ -z "$UNTRACKED" ] || { echo "FATAL: untracked files under source/:"; echo "$UNTRACKED"; exit 1; }
(cd "$ROOT/source" && git ls-files -z --cached -- . | xargs -0 cp -a --parents -t "$ST/")
mkdir -p "$ST/$P/kit"
cp "$ROOT"/kit/runtime/{about.js,about.css,changes.php,install-notes.sh} "$ST/$P/kit/"
sed -i "s|@@TITLE@@|LLDP for Unraid|g" "$ST/$P/kit/install-notes.sh"
printf '%s\n' "$CHANGES" >"$ST/$P/kit/changes.txt"
cp "$HERE/about.page.in" "$ST/$P/ULLDPDabout.page"
cp "$ROOT/LICENSE" "$ST/$P/LICENSE"
find "$ST" -type d -exec chmod 755 {} +
find "$ST" -type f -exec chmod 644 {} +
EXEC=("$ST/etc/rc.d/rc.lldpd" "$ST/install/doinst.sh" "$ST/$P/kit/install-notes.sh" "$ST"/$P/scripts/*)
chmod 755 "${EXEC[@]}"
for f in "${EXEC[@]}"; do bash -n "$f"; done
while IFS= read -r -d '' f; do
  L=$(php -d short_open_tag=1 -l "$f" 2>&1) || { echo "FATAL: php -l failed: $L"; exit 1; }
done < <(find "$ST/$P" \( -name '*.page' -o -name '*.php' \) -print0)

# archive/ keeps only the package of this version
mkdir -p "$OUT"
find "$OUT" -maxdepth 1 -name 'ulldpd-*' ! -name "ulldpd-${VERSION}-x86_64-1.txz*" -delete
# installpkg runs install/doinst.sh only when members are named like makepkg's ("install/...", not "./install/...")
tar -C "$ST" --owner=0 --group=0 --numeric-owner --sort=name \
    --mtime="$(tr . - <<<"${VERSION:0:10}") 00:00:00 UTC" --transform='s,^\./\(.\),\1,' -cJf "$OUT/$PKG" .
LIST=$(tar -tJvf "$OUT/$PKG")
grep -q ' install/doinst.sh$' <<<"$LIST" || { echo "FATAL: install/doinst.sh not at the archive's top"; exit 1; }
ROOTENT=$(sed -n 1p <<<"$LIST")
echo "archive root entry: $ROOTENT"
case "$(awk '{print $1}' <<<"$ROOTENT")" in drwxr-xr-x) ;; *) echo "FATAL: archive root is not drwxr-xr-x"; rm -f "$OUT/$PKG"; exit 1 ;; esac
awk '$1 ~ /^d/ && $1 != "drwxr-xr-x" {bad=1; print "FATAL dir mode: " $0} END{exit bad}' <<<"$LIST"
awk '$2 != "0/0" {bad=1; print "FATAL owner: " $0} END{exit bad}' <<<"$LIST"
cd "$OUT"
md5sum "$PKG" > "$PKG.md5"
sha256sum "$PKG" > "$PKG.sha256"
ent() { sed -i "s|^<!ENTITY $1 .*|<!ENTITY $1 \"$2\">|" "$PLG"; grep -q "^<!ENTITY $1 \"$2\">" "$PLG" || { echo "FATAL: could not write $1"; exit 1; }; }
ent plgNAME "ulldpd-${VERSION}-x86_64-1"
ent plgMD5 "$(cut -d' ' -f1 "$PKG.md5")"
ent plgSHA256 "$(cut -d' ' -f1 "$PKG.sha256")"
ent lldpdMD5 "$(md5sum "$ROOT/packages/$LLDPD.txz" | cut -d' ' -f1)"
ent lldpdSHA256 "$(sha256sum "$ROOT/packages/$LLDPD.txz" | cut -d' ' -f1)"
php -r '$d=new DOMDocument(); exit(@$d->load($argv[1], LIBXML_NOENT) ? 0 : 1);' "$PLG" || { echo "FATAL: $PLG is not well-formed XML"; exit 1; }
{ echo "# Changelog"; echo
  echo "Copied by the build from the <CHANGES> block of plugin/ulldpd.plg; edit the .plg, not this file."; echo
  # this fork's versions (date plus letter); the earlier ones, by the original authors, stay in the .plg
  awk '/^###/ { if ($0 !~ /^###[0-9]{4}\.[0-9]{2}\.[0-9]{2}[a-z]$/) exit } { print }' <<<"$CHANGES" \
    | sed -e 's/^###/\n## /' | sed '1{/^$/d}'
  echo; echo "Earlier versions, by the original authors: the <CHANGES> block of plugin/ulldpd.plg."
} >"$ROOT/CHANGELOG.md"
echo "Built $OUT/$PKG"
cat "$PKG.md5" "$PKG.sha256"
