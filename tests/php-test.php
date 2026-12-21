<?php
/* tests/php-test.php - the PHP side on example data, on a workstation (php tests/php-test.php).
 * Reads and writes only a temp directory. Exits non-zero on a failure. */
require __DIR__ . '/../source/usr/local/emhttp/plugins/ulldpd/include/ulldpd_config.php';

$fail = 0;
/* a PHP warning or notice in the tested code is a failure */
set_error_handler(function ($no, $str, $file, $line) { global $fail; if (!(error_reporting() & $no)) return false;   /* silenced with @ */ echo "FAIL PHP message: $str in " . basename($file) . ":$line\n"; $fail = 1; return true; });
function check($name, $ok) { global $fail; echo ($ok ? 'ok   ' : 'FAIL ') . $name . "\n"; if (!$ok) $fail = 1; }
$T = sys_get_temp_dir() . '/ulldpd-test-' . getmypid();
if (!mkdir($T, 0700)) { echo "FAIL cannot create $T\n"; exit(2); }
register_shutdown_function(function () use ($T) { foreach (glob("$T/{,.}[!.]*", GLOB_BRACE) as $f) @unlink($f); @rmdir($T); });

/* 1. per-port keys of an interface with a hyphen in its name */
file_put_contents("$T/a.cfg", "IFACES=\"eth*\"\nPORT_STATUS_eth-backup=\"disabled\"\nPORT_ID_shim-br0=\"uplink-b\"\nPORT_DESCR_eth0_x2e_5=\"tagged\"\nPORT_STATUS_eth1=\"rx-only\"\n");
$cfg = ulldpd_load_cfg("$T/a.cfg");
check('per-port key with a hyphen is read (PORT_STATUS_eth-backup)', ($cfg['ports']['eth-backup']['status'] ?? '') === 'disabled');
check('per-port ID with a hyphen is read (PORT_ID_shim-br0)', ($cfg['ports']['shim-br0']['id'] ?? '') === 'uplink-b');
check('control: a key without a hyphen is read', ($cfg['ports']['eth1']['status'] ?? '') === 'rx-only');
check('control: _x2e_ still means a dot', ($cfg['ports']['eth0.5']['descr'] ?? '') === 'tagged');
file_put_contents("$T/b.cfg", "SER-VICE=\"enable\"\nSERVICE-X=\"enable\"\nPORT_STATUS_-eth0=\"disabled\"\n");
$cfg = ulldpd_load_cfg("$T/b.cfg");
check('a hyphen does not make an unknown key a known one', $cfg['SERVICE'] === 'disable' && $cfg['ports'] === [] && count($cfg) === count(ULLDPD_DEFAULTS) + 1);

/* 2. the largest state the limits allow is stored and read back */
function worst_state($char) {
    $txt = str_repeat($char, 64);
    $raw = ['v' => 1, 'neighbors' => [], 'previous' => [], 'events' => [], 'meta' => ['seeded' => true, 'start' => 1765400000, 'learn' => false,
            'dirty' => true, 'boot_written' => 1765400000, 'hold_until' => 1765400000, 'absent' => [],
            'rl' => ['win' => 1765400000, 'sent' => 1000, 'supp' => 100000, 'pend' => 100000, 'last' => []]]];
    for ($i = 0; $i < 80; $i++) {                       /* more than the limit of 64: the cleaner cuts */
        $if = sprintf('bond%04d.%04d', $i, $i);          /* 14 characters */
        $e = ['if' => $if, 'name' => $txt, 'chassis' => sprintf('%02d', $i) . mb_substr($txt, 2), 'port' => $txt, 'portdescr' => $txt,
              'first' => 1765400000, 'last' => 1765400000, 'until' => 1765400000];
        $k = ulldpd_nkey(ulldpd_hist_entry($e));
        $raw['neighbors'][$k] = $e;
        $raw['previous'][$if] = $e;                     /* the previous neighbour is kept per interface */
        $raw['meta']['absent'][$k] = 1765400000;
    }
    for ($i = 0; $i < 30; $i++) $raw['events'][] = ['t' => 1765400000, 'if' => 'bond0000.0000', 'kind' => 'changed', 'name' => $txt, 'port' => $txt, 'old_name' => $txt, 'old_port' => $txt];
    for ($i = 0; $i < 220; $i++) $raw['meta']['rl']['last'][sprintf('bond%04d.%04d|changed%017d', $i, $i, $i)] = 1765400000;
    return ulldpd_hist_clean($raw);
}
foreach (['ASCII' => 'x', 'two-byte (ä)' => "\u{e4}", 'three-byte (CJK)' => "\u{4e2d}", 'four-byte (emoji)' => "\u{1F600}"] as $label => $ch) {
    $s = worst_state($ch);
    $file = "$T/state.json";
    @unlink($file);
    $ok = ulldpd_write_json_atomic($file, $s, 0600);
    $size = $ok ? filesize($file) : -1;
    $old = strlen(json_encode($s, JSON_UNESCAPED_SLASHES | JSON_INVALID_UTF8_SUBSTITUTE));
    echo "     $label: " . count($s['neighbors']) . " neighbors, stored $size bytes (limit " . ULLDPD_HIST_MAXFILE . "; with \\u escapes: $old bytes)\n";
    check("largest state with $label texts is stored", $ok && $size > 0 && $size <= ULLDPD_HIST_MAXFILE);
    $back = ulldpd_json_file($file);
    check("largest state with $label texts reads back unchanged", $back !== null && ulldpd_hist_clean($back) === $s);
}
echo '     ' . count($s['neighbors']) . ' neighbors, ' . count($s['previous']) . ' previous, ' . count($s['events']) . ' events, ' . count($s['meta']['absent']) . ' absent, ' . count($s['meta']['rl']['last']) . " rate-limit keys\n";
check('control: the state is the largest one: 64 neighbors, 64 previous ones, 20 events', count($s['neighbors']) === 64 && count($s['previous']) === 64 && count($s['events']) === ULLDPD_HIST_EVENTS);
check('control: a state above the limit is still refused', ulldpd_write_json_atomic("$T/big.json", ['x' => str_repeat('y', ULLDPD_HIST_MAXFILE)]) === false && !file_exists("$T/big.json"));
check('the persistent part of the largest state fits too', strlen(json_encode(['v' => 1, 'neighbors' => $s['neighbors'], 'previous' => $s['previous'], 'events' => $s['events']], JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE)) <= ULLDPD_HIST_MAXFILE);

/* 3. max frame size against the local MTU */
function warn_mfs($mfs, $mtu) {
    $row = ['iface' => 'eth0', 'detail' => ['mfs' => (string)$mfs, 'autoneg' => null]];
    $links = ['eth0' => ['mtu' => $mtu, 'speed' => 0, 'master' => '', 'bond' => null]];
    return implode(' ', ulldpd_neighbor_warnings($row, $links));
}
check('MFS 1518 with MTU 1500: no warning', warn_mfs(1518, 1500) === '');
check('MFS 1522 with MTU 1500: no warning', warn_mfs(1522, 1500) === '');
check('MFS 9018 with MTU 9000: no warning', warn_mfs(9018, 9000) === '');
check('MFS 1518 with MTU 9000: warning', strpos(warn_mfs(1518, 9000), 'smaller than the local MTU (9000)') !== false);
check('MFS 9000 with MTU 9000: full-frame warning (a 9000 byte frame carries 8982)', strpos(warn_mfs(9000, 9000), 'smaller than a full frame of the local MTU (9000 + 18') !== false);
check('MFS 9017 with MTU 9000: full-frame warning', strpos(warn_mfs(9017, 9000), 'full frame') !== false);
check('MFS 8999 with MTU 9000: the plain warning, once', substr_count(warn_mfs(8999, 9000), 'Remote max frame size') === 1 && strpos(warn_mfs(8999, 9000), 'full frame') === false);
check('control: no MFS, no warning', warn_mfs('', 9000) === '' && warn_mfs('abc', 9000) === '' && warn_mfs(1518, 0) === '');

/* 4. speed of a MAU type as lldpd 1.0.23 prints it */
$want = ['10BaseT - UTP MAU' => 10, '10BaseTHD - UTP MAU, half duplex mode' => 10, '100BaseTXFD - 2 pair category 5 UTP, full duplex mode' => 100,
    '1000BaseTFD - Four-pair Category 5 UTP, full duplex mode' => 1000, '1000baseKX - X backplane, full duplex mode only' => 1000,
    '10GbaseT - Four-pair Category 6A or better, full duplex mode only' => 10000, '10GigBaseSR - R fiber over 850 nm optics' => 10000,
    '10GigBaseLR - R fiber over 1310 nm optics' => 10000, '10GigBaseCX4 - X copper over 8 pair 100-Ohm balanced cable' => 10000,
    '10GigBaseX - X PCS/PMA, unknown PMD.' => 10000, '2p5GigT - 2.5GBASE-T Four-pair twisted-pair balanced copper cabling PHY' => 2500,
    '5GigT - 5GBASE-T Four-pair twisted-pair balanced copper cabling PHY' => 5000, '2p5GbaseX - 2.5GBASE-X PCS/PMA over undefined PMD' => 2500,
    '5GbaseR - 5GBASE-R PCS/PMA over undefined PMD' => 5000, '25GbaseT - Four-pair twisted-pair balanced copper cabling' => 25000,
    '40GbaseT - Four-pair twisted-pair balanced copper cabling' => 40000, '100GbaseCR4 - 100GBASE-R PCS/PMA over 4 lane shielded copper balanced cable' => 100000,
    '100baseT1 - 100BASE-T1 Single balanced twisted-pair copper cabling PHY' => 100, '2BaseTL - Voice grade UTP copper, up to 2700m, optional PAF' => 2,
    '2p5GigT' => 2500, '5GigT' => 5000, ' 10GigBaseSR' => 10000,
    /* unknown on purpose */
    'AUI - No internal MAU, view from AUI' => 0, 'Foirl - FOIRL MAU' => 0, '10PassTS - Voice grade UTP copper, up to 750m, optional PAF' => 0,
    '10Broad36 - Broadband DTE MAU' => 0, '10G1GbasePRXD1 - One single-mode fiber asymmetric-rate EPON OLT, low power budget (PRX10)' => 0,
    '10GigTwinax' => 0, '5GigTx' => 0, 'unknown' => 0, '' => 0];
$bad = [];
foreach ($want as $mau => $mbps) if (ulldpd_mau_speed($mau) !== $mbps) $bad[] = "$mau => " . ulldpd_mau_speed($mau) . " (want $mbps)";
foreach ($bad as $b) echo "     $b\n";
check('MAU type speeds (' . count($want) . ' names, ' . count($bad) . ' wrong)', !$bad);
/* every name of lldpd 1.0.23 (tests/fixtures/mau-types.txt, from liblldpctl.so of the package): only the listed kinds stay unknown */
$zero = [];
$names = file(__DIR__ . '/fixtures/mau-types.txt', FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES);
foreach ($names as $n) if (ulldpd_mau_speed($n) === 0 && !preg_match('/\A(AUI|Foirl|10Broad36|10PassTS|\d+G\d+Gbase|\d+GPASS)/i', $n)) $zero[] = $n;
foreach ($zero as $z) echo "     no speed: $z\n";
check('every MAU name of lldpd 1.0.23 with one speed gives a speed (' . count($names) . ' names, ' . count($zero) . ' without)', count($names) > 100 && !$zero);
$row = ['iface' => 'eth0', 'detail' => ['mfs' => '', 'autoneg' => ['current' => '10GigBaseSR - R fiber over 850 nm optics']]];
$w = implode(' ', ulldpd_neighbor_warnings($row, ['eth0' => ['mtu' => 1500, 'speed' => 1000, 'master' => '', 'bond' => null]]));
check('a 10GigBaseSR neighbor on a 1 Gb/s link is reported', strpos($w, 'Remote operational speed (10 Gb/s) differs') !== false);
$w = implode(' ', ulldpd_neighbor_warnings($row, ['eth0' => ['mtu' => 1500, 'speed' => 10000, 'master' => '', 'bond' => null]]));
check('control: the same neighbor on a 10 Gb/s link is not', $w === '');

/* 5. notification text never starts with "-" */
foreach (['- -x', '--help', '-  --e', ' -x', '- - - -i alert', '-'] as $in) {
    $out = ulldpd_notify_text($in);
    check('notification text of "' . $in . '" does not start with "-" (got "' . $out . '")', $out === '' || $out[0] !== '-');
}
check('control: other text is unchanged', ulldpd_notify_text('sw-core-1 port 12') === 'sw-core-1 port 12' && ulldpd_notify_text(' a - b ') === 'a - b');

/* 6. CSRF: Unraid's local_prepend.php checks the token on every POST, ends the request on a bad one and removes it
 *    from $_POST / $_SERVER; a second comparison here used to answer every page poll with 403 */
$_SERVER['REQUEST_METHOD'] = 'POST'; $_POST = []; unset($_SERVER['HTTP_X_CSRF_TOKEN']);
check('control: without the prepend, a POST without a token is refused', ulldpd_csrf_ok() === false);
$_POST = ['csrf_token' => 'ABCDEF0123456789'];
check('control: without the prepend and without var.ini, a POST with a token is refused', ulldpd_csrf_ok() === false);
if (!function_exists('csrf_terminate')) {   /* stands for the prepend; inside a block so PHP declares it here, not at compile time */
    function csrf_terminate($reason) { echo "FAIL csrf_terminate($reason) called by the test\n"; exit(1); }
}
$_POST = [];
check('after the prepend accepted and removed the token, the POST is accepted', ulldpd_csrf_ok() === true);
$_POST = ['csrf_token' => 'ABCDEF0123456789'];
check('a token the prepend left in place is still compared (no var.ini here: refused)', ulldpd_csrf_ok() === false);
$_POST = []; $_SERVER['HTTP_X_CSRF_TOKEN'] = 'ABCDEF0123456789';
check('a header token the prepend left in place is still compared (refused)', ulldpd_csrf_ok() === false);
unset($_SERVER['HTTP_X_CSRF_TOKEN']); $_SERVER['REQUEST_METHOD'] = 'GET';
check('a GET is never accepted as CSRF-checked', ulldpd_csrf_ok() === false);

exit($fail);
