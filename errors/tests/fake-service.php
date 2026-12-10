<?php

declare(strict_types=1);

/*
 * A stand-in for My Beast Errors' API (handover/errors-revisit/API.md), for tests/run.sh:
 * `php -S 127.0.0.1:<port> fake-service.php` with FAKE_STATE=<folder>. It answers each endpoint in both shapes: JSON,
 * and plain text for a call that accepts text/plain. It writes down what it was sent in the state folder:
 *   requests   one line per call: METHOD path ?query
 *   accept     the last Accept header
 *   posted     the last POST: its path on the first line, its body as it came after it
 * A file in the state folder changes it:
 *   down       every call answers 503
 *   ended      the subscription ended: reads are answered, a POST is 402
 *   unknown    the issue is unknown: 404
 *   health     the verdicts a health call answers with, one a line, each call the next (the last one stays):
 *              clean, broken, early or unheard
 *   staging    the release ran on staging first: how many issues it made there are still open with production
 *              never having had them (a number; 0: it made none). Absent, the project has no environment before
 *              production, and the answer says nothing of it
 *   empty      the issue list is empty
 *   more       the issue list says there is another page
 *   refuse-list   a release's call with packages answers 422 on `packages`, as the service does a list it won't take
 *   too-big       a release's call with packages answers 413 with a page, as what stands before the service may
 *   refuse-other  a release's call answers 422 on `version`
 *   said          JSON over what a release's answer says of its packages
 * A release's call (POST /api/v1/releases, the server secret only) writes each body it was sent, a line each, in
 * `releases`, and answers JSON whatever it accepts, as the service does.
 * Keys: AGENT answers everything, SERVER only reads (a POST is 403) and says a release is live, any other is 401.
 */

$state = getenv('FAKE_STATE') ?: sys_get_temp_dir();
$method = $_SERVER['REQUEST_METHOD'];
$path = (string) parse_url($_SERVER['REQUEST_URI'], PHP_URL_PATH);
$agent = 'ak_testkey000000001.secret-secret-secret-secret-secret-secret-123';
$server = 'sk_testkey000000001.secret-secret-secret-secret-secret-secret-123';
$id = '0197a5e2-1111-7222-8333-444455556666';
$reference = '7F3A9C21';
$plainAsked = str_contains(strtolower($_SERVER['HTTP_ACCEPT'] ?? ''), 'text/plain');

$answer = function (int $status, array $body, string $plain) use ($plainAsked): never {
    http_response_code($status);
    if ($plainAsked) {
        header('Content-Type: text/plain; charset=utf-8');
        echo rtrim($plain, "\n")."\n";
    } else {
        header('Content-Type: application/json');
        echo json_encode($body, JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE);
    }
    exit;
};
$refuse = fn (int $status, string $message) => $answer($status, ['message' => $message], $message);

file_put_contents("$state/requests", "$method $path ?".($_SERVER['QUERY_STRING'] ?? '')."\n", FILE_APPEND);
file_put_contents("$state/accept", $_SERVER['HTTP_ACCEPT'] ?? '');

if (is_file("$state/down")) {
    $refuse(503, 'down for the test');
}

$sent = $_SERVER['HTTP_AUTHORIZATION'] ?? '';
if ($sent !== "Bearer $agent" && $sent !== "Bearer $server") {
    $refuse(401, 'unauthenticated');
}
if ($method === 'POST' && is_file("$state/ended")) {
    $refuse(402, "Shop's subscription ended on 29.10.2026: nothing new is taken in or added. Renew it at My Beast.");
}
if ($method === 'POST' && $path === '/api/v1/releases') {
    $json = function (int $status, array $body): never {
        http_response_code($status);
        header('Content-Type: application/json');
        echo json_encode($body, JSON_UNESCAPED_SLASHES);
        exit;
    };
    if ($sent !== "Bearer $server") {
        $json(401, ['message' => 'unauthenticated']);
    }
    $body = (string) file_get_contents('php://input');
    file_put_contents("$state/releases", $body."\n", FILE_APPEND);
    file_put_contents("$state/content-type", $_SERVER['CONTENT_TYPE'] ?? '');
    $sentRelease = json_decode($body, true);
    $listed = is_array($sentRelease['packages'] ?? null);
    if (is_file("$state/refuse-other")) {
        $json(422, ['message' => 'The version format is invalid.', 'field' => 'version']);
    }
    if ($listed && is_file("$state/refuse-list")) {
        $json(422, ['message' => '`packages.npm[0]`: a name is 1-214 letters, digits and @ / . _ ~ * ! + -.', 'field' => 'packages']);
    }
    if ($listed && is_file("$state/too-big")) {
        http_response_code(413);
        header('Content-Type: text/html');
        echo '<html><body><h1>413 Request Entity Too Large</h1></body></html>';
        exit;
    }
    $count = 0;
    foreach (['composer', 'npm'] as $ecosystem) {
        $count += count($sentRelease['packages'][$ecosystem] ?? []);
    }
    $said = ['count' => $count, 'first' => true, 'before' => '1.4.1', 'compared' => true, 'cut' => ($sentRelease['packages']['cut'] ?? false) === true,
        'changed' => 4, 'added' => 1, 'removed' => 0, 'up' => 2, 'down' => 1, 'major' => 1, 'minor' => 1, 'patch' => 1, 'other' => 0];
    if (is_file("$state/said")) {
        $said = (array) json_decode((string) file_get_contents("$state/said"), true) + $said;
    }
    $json(200, ['version' => $sentRelease['version'] ?? null, 'environment' => $sentRelease['environment'] ?? null, 'notified' => 2] + ($listed ? ['packages' => $said] : []));
}
if ($method === 'POST' && $sent !== "Bearer $agent") {
    $refuse(403, 'A server secret reads. Triage takes an agent key.');
}

$issue = [
    'id' => $id, 'title' => 'RuntimeException: Resend rate limit', 'culprit' => 'Handover->send',
    'level' => 'error', 'status' => 'unresolved', 'why' => ['regressed', 'customers'], 'platform' => 'php',
    'environment' => 'production', 'first_seen' => '2026-12-01T10:00:00Z', 'last_seen' => '2026-12-01T16:59:02Z',
    'events' => 350, 'events_1h' => 2, 'events_24h' => 14, 'people_24h' => 3, 'regressed_at' => '2026-12-01T16:00:00Z',
    'first_release' => '20261127-185045-267e1247',
    'last_release' => '20261201-101500-ab12cd34', 'snoozed_until' => null, 'assigned' => false,
    'url' => "https://services.my-beast.com/acme/shop/errors/issues/$id",
];

if ($method === 'GET' && $path === '/api/v1/me') {
    $kind = $sent === "Bearer $agent" ? 'agent' : 'server';
    $answer(200, [
        'workspace' => 'acme', 'project' => 'shop', 'name' => 'Shop', 'key' => $kind, 'may' => $kind === 'agent' ? ['read', 'triage'] : ['read'],
        'environments' => [['name' => 'production', 'production' => true, 'heard' => '2026-12-01T16:59:02Z', 'release' => '20261127-185045-267e1247']],
    ], "connected acme/shop $kind\nproduction (production): heard 2026-12-01T16:59:02Z, release 20261127-185045-267e1247\nstaging: not heard");
}

if ($method === 'GET' && $path === '/api/v1/issues') {
    $none = is_file("$state/empty");
    $more = is_file("$state/more");
    $answer(200, [
        'issues' => $none ? [] : [$issue], 'environment' => $_GET['environment'] ?? 'production', 'tab' => $_GET['tab'] ?? 'inbox',
        'page' => (int) ($_GET['page'] ?? 1), 'more' => $more, 'total' => $none ? 0 : ($more ? 30 : 1),
    ], $none ? "issues 0 0 no" : sprintf(
        "issues 1 %d %s\n%s  regressed, customers · 14 in 24 h · 3 people\n  RuntimeException: Resend rate limit - Handover->send",
        $more ? 30 : 1, $more ? 'yes' : 'no', $id,
    ));
}

if ($method === 'GET' && preg_match('#^/api/v1/issues/([^/]+)$#', $path, $m) === 1) {
    if (is_file("$state/unknown") || ! in_array($m[1], [$id, $reference, strtolower($reference)], true)) {
        $refuse(404, 'No such issue in this project.');
    }
    $markdown = "# RuntimeException: Resend rate limit\n\nTimes are UTC.\n\n→ Handover->send  app/Mail/Handover.php:88\n```\n>   88  \$mail->send();\n```";
    $answer(200, [
        'issue' => $issue + ['notes' => []],
        'event' => ['id' => 'e1', 'reference' => $reference, 'at' => '2026-12-01T16:59:02Z'],
        'differs' => [], 'markdown' => $markdown,
    ], "issue $id unresolved\n$markdown");
}

if ($method === 'POST' && preg_match('#^/api/v1/issues/([^/]+)/(resolve|reopen|snooze|notes)$#', $path, $m) === 1) {
    file_put_contents("$state/posted", "$method $path\n".file_get_contents('php://input'));
    if (is_file("$state/unknown") || $m[1] !== $id) {
        $refuse(404, 'No such issue in this project.');
    }
    [$status, $done, $words] = match ($m[2]) {
        'resolve' => ['resolved', 'resolved', 'Resolved. If it happens again in a newer release, it opens again as a regression.'],
        'reopen' => ['unresolved', 'reopened', 'Open again.'],
        'snooze' => ['unresolved', 'snoozed', 'Snoozed until 2026-12-02 17:00 UTC. It comes back by itself.'],
        'notes' => ['unresolved', 'noted', 'Noted on the issue.'],
    };
    $answer(200, ['id' => $id, 'status' => $status, 'snoozed_until' => $m[2] === 'snooze' ? '2026-12-02T17:00:00Z' : null, 'words' => $words], "$done $id\n$words");
}

if ($method === 'GET' && preg_match('#^/api/v1/releases/([^/]+)/health$#', $path, $m) === 1) {
    $steps = is_file("$state/health") ? array_values(array_filter(array_map('trim', file("$state/health") ?: []))) : ['clean'];
    $at = (int) @file_get_contents("$state/health-at");
    file_put_contents("$state/health-at", (string) ($at + 1));
    $verdict = $steps[min($at, count($steps) - 1)];
    $left = $verdict === 'early' ? 840 : 0;
    $broken = $verdict === 'broken';
    $words = match ($verdict) {
        'clean' => "Clean: no new issue, none back and none firing faster in r1's first 30 minutes in production (3 events of known issues).",
        'broken' => "Not clean: 1 new issue in r1's first 30 minutes in production.",
        'early' => 'Nothing wrong so far: no new issue, none back and none firing faster in r1 in production. 14 minutes of its first 30 minutes to go.',
        'unheard' => 'Errors has not heard r1 in production: no check-in named it, no error of its came, no deploy said it went live. It cannot say the release is clean.',
    };
    $new = $broken ? [['id' => $id, 'title' => 'RuntimeException: Resend rate limit', 'level' => 'error', 'events' => 12, 'people' => 3, 'url' => $issue['url']]] : [];

    // What the release made before production, as the service says it beside the verdict: the first line's fourth
    // word is the number still open, there only when it is above 0.
    $before = ['still_open' => 0, 'words' => null, 'environments' => []];
    $beforeLines = '';
    if (is_file("$state/staging")) {
        $open = (int) file_get_contents("$state/staging");
        $made = [];
        for ($i = 1; $i <= $open; $i++) {
            $made[] = ['id' => substr($id, 0, -1).$i, 'title' => 'CouponGone: The coupon is gone', 'level' => 'error', 'status' => 'unresolved', 'events' => 2, 'first_seen' => '2026-12-01T09:10:00Z', 'first_release' => 'r1', 'url' => $issue['url'], 'production' => null];
        }
        $said = 'r1 on staging: '.($open === 0 ? 'no issue' : ($open === 1 ? '1 issue' : "$open issues")).' production never had. Staging heard 14 requests of r1: that\'s thin, so no '.($open === 0 ? '' : 'other ').'new issue there proves little. Errors hasn\'t heard r1 in production yet.';
        $before = ['still_open' => $open, 'words' => $said, 'environments' => [[
            'environment' => 'staging', 'release' => 'r1', 'order' => 'list', 'began' => '2026-12-01T09:00:00Z',
            'heard' => ['counted' => true, 'requests' => 14, 'runs' => 0, 'thin' => true], 'issues' => $made, 'carried' => [],
            'never_in_production' => $open, 'arrived' => 0, 'in_production' => null, 'words' => $said,
        ]]];
        $beforeLines = "\nBefore production - $said";
        foreach ($made as $one) {
            $beforeLines .= "\n{$one['id']}  {$one['title']} (2 events on staging) - production never had it";
        }
    }

    $answer(200, [
        'release' => urldecode($m[1]), 'environment' => $_GET['environment'] ?? 'production', 'verdict' => $verdict,
        'from' => '2026-12-01T10:15:00Z', 'until' => '2026-12-01T10:45:00Z', 'seconds_left' => $left,
        'heard' => $verdict === 'unheard' ? null : '2026-12-01T10:15:00Z', 'new' => $new, 'regressed' => [], 'worse' => [], 'events' => 3, 'people' => 0,
        'before_production' => $before, 'words' => $words,
    ], "health $verdict $left".($before['still_open'] > 0 ? ' '.$before['still_open'] : '')."\n$words".($broken ? "\n$id  RuntimeException: Resend rate limit (12 events, 3 people)" : '').$beforeLines);
}

$refuse(404, 'no such route in the fake');
