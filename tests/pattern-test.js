// tests/pattern-test.js - every pattern="" of the settings page compiles the way a browser compiles it
// (HTML: new RegExp("^(?:" + pattern + ")$", "v"); a pattern that does not compile is ignored without a message).
// node tests/pattern-test.js   Exits non-zero on a failure.
'use strict';
const fs = require('fs');
const path = require('path');
const page = fs.readFileSync(path.join(__dirname, '../source/usr/local/emhttp/plugins/ulldpd/ULLDPDsettings.page'), 'utf8');
let fail = 0;
const check = (name, ok) => { console.log((ok ? 'ok   ' : 'FAIL ') + name); if (!ok) fail = 1; };

// ulldpd_txt($cfg, 'KEY', 'Label', 'help', 'PATTERN', max, 'placeholder'): PHP single-quoted strings
const re = /ulldpd_txt\(\$ulldpd_cfg, '([A-Z_]+)', '(?:[^'\\]|\\.)*', '(?:[^'\\]|\\.)*', '((?:[^'\\]|\\.)*)', (\d+)/g;
const unquote = s => s.replace(/\\(['\\])/g, '$1');     // PHP single quotes: only \' and \\ are escapes
const fields = {};
for (let m; (m = re.exec(page)) !== null;) fields[m[1]] = unquote(m[2]);
const calls = (page.match(/^\s*ulldpd_txt\(/gm) || []).length;
check(`all ${calls} text fields were found (${Object.keys(fields).length})`, calls >= 9 && Object.keys(fields).length === calls);

const compiled = {};
for (const [key, pat] of Object.entries(fields)) {
  let err = '';
  try { compiled[key] = new RegExp('^(?:' + pat + ')$', 'v'); } catch (e) { err = e.message; }
  check(`${key}: the pattern compiles with the v flag${err ? ' (' + err + ')' : ''}`, err === '');
}
const accepts = (key, v) => !!compiled[key] && compiled[key].test(v);
check('PORTID_LOCAL accepts unraid-%i and "a (b) [c]"', accepts('PORTID_LOCAL', 'unraid-%i') && accepts('PORTID_LOCAL', 'a (b) [c]'));
check('PORTID_LOCAL refuses a quote and a semicolon', !!compiled.PORTID_LOCAL && !accepts('PORTID_LOCAL', 'a"b') && !accepts('PORTID_LOCAL', 'a;b'));
check('PORTDESCR accepts "Unraid %i (rack 3)"', accepts('PORTDESCR', 'Unraid %i (rack 3)'));
check('PORTDESCR refuses a backtick and 101 characters', !!compiled.PORTDESCR && !accepts('PORTDESCR', 'a`b') && !accepts('PORTDESCR', 'x'.repeat(101)));
check('control: SYSDESCR accepts parentheses, refuses $', accepts('SYSDESCR', 'Unraid (test)') && !accepts('SYSDESCR', 'a$b'));
check('control: IFACES accepts eth*,!eth2 and refuses a space', accepts('IFACES', 'eth*,!eth2') && !accepts('IFACES', 'eth0 eth1'));
process.exit(fail);
