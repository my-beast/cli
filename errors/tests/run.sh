#!/usr/bin/env bash
# The CLI's tests: mybeast-errors against a stand-in of the service's API (tests/fake-service.php, php -S), which
# answers each endpoint of handover/errors-revisit/API.md in JSON and in plain text and writes down what it was sent.
# Run it with the bash the CLI must work with: `/bin/bash tests/run.sh` (3.2 on macOS). A release's lock files are
# tests/locks: one front end in every kind of lock, and composer.lock, as mybeast/errors-laravel's tests have them.

set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
CLI="$HERE/../mybeast-errors"
ROOT=$(mktemp -d "${TMPDIR:-/tmp}/mybeast-errors-tests.XXXXXX")
KEY='ak_testkey000000001.secret-secret-secret-secret-secret-secret-123'
SECRET='sk_testkey000000001.secret-secret-secret-secret-secret-secret-123'
ID='0197a5e2-1111-7222-8333-444455556666'
OTHER='0197a5e2-9999-7222-8333-444455556666'
PASSED=0 FAILED=0 SERVER=

finish() {
    [ -z "$SERVER" ] || { kill "$SERVER" 2>/dev/null; wait "$SERVER" 2>/dev/null; }
    rm -rf "$ROOT"
}
trap finish EXIT

# A free port for the stand-in.
PORT=$((20000 + RANDOM % 9000))
while curl --silent --max-time 1 "http://127.0.0.1:$PORT/" >/dev/null 2>&1; do PORT=$((PORT + 1)); done
mkdir -p "$ROOT/state" "$ROOT/home"
FAKE_STATE="$ROOT/state" php -S "127.0.0.1:$PORT" "$HERE/fake-service.php" >"$ROOT/server.log" 2>&1 &
SERVER=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do curl --silent --max-time 1 "http://127.0.0.1:$PORT/" >/dev/null 2>&1 && break; sleep 0.2; done

fresh() { rm -rf "$ROOT/state" && mkdir -p "$ROOT/state"; }

cli() { # the CLI as a deploy script runs it, with settings in the environment and no config file
    env -u MYBEAST_ERRORS_KEY -u MYBEAST_ERRORS_URL -u MYBEAST_ERRORS_SECRET -u MYBEAST_ERRORS_RELEASE \
        HOME="$ROOT/home" MYBEAST_ERRORS_CONFIG="$ROOT/none" \
        MYBEAST_ERRORS_GATE_EVERY="${EVERY_NOW-0}" MYBEAST_ERRORS_GATE_UNHEARD="${UNHEARD_NOW-600}" \
        MYBEAST_ERRORS_URL="${URL_NOW-http://127.0.0.1:$PORT}" MYBEAST_ERRORS_KEY="${KEY_NOW-$KEY}" \
        ${SECRET_NOW+MYBEAST_ERRORS_SECRET=$SECRET_NOW} ${RELEASE_NOW+MYBEAST_ERRORS_RELEASE=$RELEASE_NOW} /bin/bash "$CLI" "$@"
}

check() { # $1 what, then a condition
    local what=$1
    shift
    if "$@"; then
        PASSED=$((PASSED + 1))
    else
        FAILED=$((FAILED + 1))
        printf 'FAILED: %s\n' "$what" >&2
    fi
}

same() { [ "$1" = "$2" ] || { printf '    expected: %q\n    got:      %q\n' "$2" "$1" >&2; return 1; }; }
has() { case $1 in *"$2"*) return 0 ;; esac; printf '    %q\n    does not hold %q\n' "$1" "$2" >&2; return 1; }
lacks() { case $1 in *"$2"*) printf '    %q\n    holds %q\n' "$1" "$2" >&2; return 1 ;; esac; return 0; }
absent() { [ ! -e "$1" ]; }

last() { grep -v '^GET /api/v1/releases' "$ROOT/state/requests" | tail -1; } # the last call the stand-in saw
calls() { grep -c "$1" "$ROOT/state/requests"; }
posted_path() { head -1 "$ROOT/state/posted"; }
posted_body() { tail -n +2 "$ROOT/state/posted"; }
code_of() { "$@" >/dev/null 2>&1; echo $?; }

# --- who am I
fresh
out=$(cli status 2>"$ROOT/err")
check 'status ends 0' same "$?" 0
check 'it says who and with what key' has "$out" 'Connected to acme/shop with an agent key.'
check 'and prints the environments' has "$out" 'production (production): heard 2026-12-01T16:59:02Z'
check 'never its own first line' lacks "$out" 'connected acme'
check 'asked for plain text' same "$(cat "$ROOT/state/accept")" 'text/plain'
check 'at the right place' same "$(last)" 'GET /api/v1/me ?'
check 'a server secret may ask too' has "$(KEY_NOW=$SECRET cli status 2>&1)" 'Connected to acme/shop with a server secret: it reads, and asks the gate.'
check 'the key is on no command line and in no log' lacks "$(cat "$ROOT/server.log")" "$KEY"

# --- the issues, every option in its place in the query
fresh
out=$(cli issues 2>"$ROOT/err")
check 'issues ends 0' same "$?" 0
check 'no option, no query' same "$(last)" 'GET /api/v1/issues ?'
check 'two lines an issue' has "$out" "$ID  regressed, customers · 14 in 24 h · 3 people"
check 'with the title and the place' has "$out" '  RuntimeException: Resend rate limit - Handover->send'
check 'without the command'"'"'s line' lacks "$out" 'issues 1 1 no'
cli issues --env staging --tab regressed --search 'rate limit' --release 20261201-101500-ab12cd34 --new-in v2 --seen 7d --limit 50 --page 2 >/dev/null 2>&1
check 'every option to its parameter' same "$(last)" 'GET /api/v1/issues ?environment=staging&tab=regressed&q=rate%20limit&release=20261201-101500-ab12cd34&introduced=v2&seen=7d&limit=50&page=2'
cli issues --env=staging --search=7F3A9C21 >/dev/null 2>&1
check '--name=value too' same "$(last)" 'GET /api/v1/issues ?environment=staging&q=7F3A9C21'
cli issues --search 'a&b=c "d"' >/dev/null 2>&1
check 'a search is encoded' same "$(last)" 'GET /api/v1/issues ?q=a%26b%3Dc%20%22d%22'
touch "$ROOT/state/empty"
check 'no issues, a line saying so' same "$(cli issues 2>&1)" 'No issues here.'
rm "$ROOT/state/empty"
touch "$ROOT/state/more"
out=$(cli issues --page 2 2>&1 >/dev/null)
check 'another page is said on stderr' has "$out" '1 of 30 shown: more with --page 3'
rm "$ROOT/state/more"
out=$(cli issues --json 2>/dev/null)
check '--json asks for JSON' same "$(cat "$ROOT/state/accept")" 'application/json'
check 'and prints the body as it came' same "$out" "$(curl -s -H 'Accept: application/json' -H "Authorization: Bearer $KEY" "http://127.0.0.1:$PORT/api/v1/issues")"
check 'a wrong tab ends 2' same "$(code_of cli issues --tab sideways)" 2
check 'a wrong --seen ends 2' same "$(code_of cli issues --seen 3h)" 2
check 'a limit over 100 ends 2' same "$(code_of cli issues --limit 101)" 2
check 'an unknown option ends 2' same "$(code_of cli issues --colour)" 2
out=$(cli issues --limit 2>&1)
check 'a missing value says what is wrong' same "$out" 'mybeast-errors: --limit needs a value (see mybeast-errors help)'

# --- one issue, by its id and by a reference
fresh
out=$(cli show "$ID" 2>"$ROOT/err")
check 'show ends 0' same "$?" 0
check 'it prints the Markdown' has "$out" '# RuntimeException: Resend rate limit'
check 'with the code' has "$out" '>   88  $mail->send();'
check 'not its own first line' lacks "$out" "issue $ID"
check 'by id' same "$(last)" "GET /api/v1/issues/$ID ?"
cli show 7F3A9C21 >/dev/null 2>&1
check 'by reference' same "$(last)" 'GET /api/v1/issues/7F3A9C21 ?'
check 'show --json is the body' has "$(cli show "$ID" --json)" '"reference":"7F3A9C21"'
check 'an id that is neither ends 2' same "$(code_of cli show nonsense)" 2
check 'no id ends 2' same "$(code_of cli show)" 2
touch "$ROOT/state/unknown"
out=$(cli show "$ID" 2>&1)
check 'an unknown issue ends 3' same "$?" 3
check 'in the service'"'"'s words alone' same "$out" 'mybeast-errors: No such issue in this project.'
rm "$ROOT/state/unknown"

# --- triage: method, path and the exact body
fresh
out=$(cli resolve "$ID" 2>"$ROOT/err")
check 'resolve ends 0' same "$?" 0
check 'it prints what the service said' same "$out" 'Resolved. If it happens again in a newer release, it opens again as a regression.'
check 'a POST to resolve' same "$(posted_path)" "POST /api/v1/issues/$ID/resolve"
check 'with no note, no body' same "$(posted_body)" ''
cli resolve "$ID" --note 'Fixed in abc123' >/dev/null 2>&1
check 'with a note' same "$(posted_body)" '{"note":"Fixed in abc123"}'
check 'there is no resolving in a release to come' same "$(code_of cli resolve "$ID" --next-release)" 2
cli resolve "$ID" --note='by =' >/dev/null 2>&1
check '--note=text' same "$(posted_body)" '{"note":"by ="}'
cli resolve "$ID" --note "$(printf 'He said "stop", then a \\ backslash.\nSecond line\twith a tab.')" >/dev/null 2>&1
check 'quotes, a backslash, a newline and a tab' same "$(posted_body)" '{"note":"He said \"stop\", then a \\ backslash.\nSecond line\twith a tab."}'
cli resolve "$ID" --note 'Привет, мир: 修正' >/dev/null 2>&1
check 'non-ASCII goes as it is' same "$(posted_body)" '{"note":"Привет, мир: 修正"}'
cli resolve "$ID" --note "$(printf 'bell\001 and escape\033 end\r')" >/dev/null 2>&1
check 'control characters as \u escapes' same "$(posted_body)" '{"note":"bell\u0001 and escape\u001b end\r"}'
check 'the JSON the stand-in got is JSON' same "$(posted_body | php -r 'echo json_decode(stream_get_contents(STDIN), true)["note"] === "bell\x01 and escape\x1b end\r" ? "yes" : "no";')" yes
cli reopen "$ID" >/dev/null 2>&1
check 'reopen: a POST, no body' same "$(posted_path)|$(posted_body)" "POST /api/v1/issues/$ID/reopen|"
check 'reopen says what was done' same "$(cli reopen "$ID" 2>&1)" 'Open again.'
cli snooze "$ID" >/dev/null 2>&1
check 'snooze for a day' same "$(posted_path)|$(posted_body)" "POST /api/v1/issues/$ID/snooze|{\"hours\":24}"
cli snooze "$ID" --hours 72 >/dev/null 2>&1
check 'snooze for 72 hours' same "$(posted_body)" '{"hours":72}'
check 'snooze 0 hours ends 2' same "$(code_of cli snooze "$ID" --hours 0)" 2
check 'snooze 721 hours ends 2' same "$(code_of cli snooze "$ID" --hours 721)" 2
cli note "$ID" 'A "note" with a \ and
a second line' >/dev/null 2>&1
check 'a note' same "$(posted_path)|$(posted_body)" "POST /api/v1/issues/$ID/notes|{\"text\":\"A \\\"note\\\" with a \\\\ and\\na second line\"}"
cli note "$ID" -- '--not an option' >/dev/null 2>&1
check 'text after -- may start with a dash' same "$(posted_body)" '{"text":"--not an option"}'
check 'a note says what was done' same "$(cli note "$ID" hi 2>&1)" 'Noted on the issue.'
check 'a note over 2000 characters ends 2' same "$(code_of cli note "$ID" "$(printf 'x%.0s' $(seq 1 2001))")" 2
check 'a note with no text ends 2' same "$(code_of cli note "$ID")" 2
check 'resolve without an id ends 2' same "$(code_of cli resolve)" 2
check 'resolve of a non-UUID ends 2' same "$(code_of cli resolve 7F3A9C21)" 2
check 'resolve with two ids ends 2' same "$(code_of cli resolve "$ID" "$OTHER")" 2
out=$(cli resolve "$OTHER" 2>&1)
check 'an unknown issue ends 3' same "$?" 3
check 'a server secret cannot triage' same "$(KEY_NOW=$SECRET cli resolve "$ID" 2>&1)" 'mybeast-errors: A server secret reads. Triage takes an agent key.'
check 'and that ends 3' same "$(KEY_NOW=$SECRET code_of cli resolve "$ID")" 3

# --- the gate, without --wait: four verdicts
fresh
for v in clean broken early unheard; do
    printf '%s\n' "$v" >"$ROOT/state/health"
    rm -f "$ROOT/state/health-at"
    out=$(cli gate --release r1 2>"$ROOT/err")
    got=$?
    case $v in clean) want=0 words='Clean: no new issue' ;; broken) want=1 words='Not clean: 1 new issue' ;; early) want=4 words='Nothing wrong so far' ;; *) want=4 words='Errors has not heard r1' ;; esac
    check "gate $v ends $want" same "$got" "$want"
    check "gate $v says the service's words" has "$out" "$words"
    check "gate $v prints no line of its own" lacks "$out" "health $v"
done
check 'broken names the issue' has "$(printf 'broken\n' >"$ROOT/state/health"; rm -f "$ROOT/state/health-at"; cli gate --release r1)" "$ID  RuntimeException: Resend rate limit (12 events, 3 people)"
check 'unheard is said' has "$(printf 'unheard\n' >"$ROOT/state/health"; rm -f "$ROOT/state/health-at"; cli gate --release r1)" 'It cannot say the release is clean.'
rm -f "$ROOT/state/health" "$ROOT/state/health-at"
cli gate --release 'v 1/2' --env staging --minutes 45 >/dev/null 2>&1
check 'release, environment and minutes in the call' same "$(grep '^GET /api/v1/releases' "$ROOT/state/requests" | tail -1)" 'GET /api/v1/releases/v%201%2F2/health ?environment=staging&minutes=45'
check 'a server secret may ask the gate' same "$(KEY_NOW=$SECRET code_of cli gate --release r1)" 0
check 'the gate without --release ends 2' same "$(code_of cli gate)" 2
check 'minutes under 5 end 2' same "$(code_of cli gate --release r1 --minutes 4)" 2
check 'an unknown option ends 2' same "$(code_of cli gate --release r1 --fast)" 2
rm -f "$ROOT/state/health-at"
out=$(cli gate --release r1 --json)
check 'gate --json is the body, with its verdict' has "$out" '"verdict":"clean"'
printf 'broken\n' >"$ROOT/state/health"; rm -f "$ROOT/state/health-at"
check 'gate --json broken ends 1' same "$(code_of cli gate --release r1 --json)" 1
printf 'early\n' >"$ROOT/state/health"; rm -f "$ROOT/state/health-at"
check 'gate --json early ends 4' same "$(code_of cli gate --release r1 --json)" 4

# --- the gate with --staging: what the release made before production gets it
fresh
printf '2\n' >"$ROOT/state/staging"
out=$(cli gate --release r1 2>"$ROOT/err")
check 'without --staging, what staging made decides nothing' same "$?" 0
check 'but the answer says it' has "$out" 'Before production - r1 on staging: 2 issues production never had. Staging heard 14 requests of r1'
check 'and names the issues' has "$out" 'CouponGone: The coupon is gone (2 events on staging) - production never had it'
check 'the number on the first line is not printed' lacks "$out" 'health clean'
out=$(cli gate --release r1 --staging 2>"$ROOT/err")
check 'with --staging a clean release ends 1 while they are open' same "$?" 1
check 'it prints the answer all the same' has "$out" 'Before production - r1 on staging: 2 issues production never had.'
check 'and says why it ended so' same "$(cat "$ROOT/err")" 'mybeast-errors: 2 issues r1 made before production are still open there, and production never had them (--staging)'
printf '1\n' >"$ROOT/state/staging"
cli gate --release r1 --staging >/dev/null 2>"$ROOT/err"
check 'one issue is said as one' same "$(cat "$ROOT/err")" 'mybeast-errors: 1 issue r1 made before production is still open there, and production never had it (--staging)'
for v in broken early unheard; do
    printf '%s\n' "$v" >"$ROOT/state/health"
    rm -f "$ROOT/state/health-at"
    check "--staging ends 1 for a release that is $v too" same "$(code_of cli gate --release r1 --staging)" 1
done
printf 'early\n' >"$ROOT/state/health"
rm -f "$ROOT/state/health-at" "$ROOT/state/requests"
check '--staging with --wait ends 1 at once' same "$(code_of cli gate --release r1 --wait --staging)" 1
check 'after one call' same "$(calls 'GET /api/v1/releases')" 1
rm -f "$ROOT/state/health" "$ROOT/state/health-at"
out=$(cli gate --release r1 --staging --json 2>/dev/null)
check '--staging --json reads the number in the body' same "$?" 1
check 'and prints the body as it came' has "$out" '"before_production":{"still_open":1,'
check 'without --staging --json ends as the verdict does' same "$(code_of cli gate --release r1 --json)" 0
printf '0\n' >"$ROOT/state/staging"
out=$(cli gate --release r1 --staging 2>"$ROOT/err")
check 'none open: --staging ends as the verdict does' same "$?" 0
check 'the answer says how thin staging was' has "$out" 'Before production - r1 on staging: no issue production never had. Staging heard 14 requests of r1'
check 'and the command adds nothing' same "$(cat "$ROOT/err")" ''
printf 'early\n' >"$ROOT/state/health"
rm -f "$ROOT/state/health-at"
check 'none open and early: 4, as ever' same "$(code_of cli gate --release r1 --staging)" 4
rm -f "$ROOT/state/health" "$ROOT/state/health-at" "$ROOT/state/staging"
check 'a project with nothing before production: --staging ends as the verdict does' same "$(code_of cli gate --release r1 --staging)" 0
check 'and --json too' same "$(code_of cli gate --release r1 --staging --json)" 0
check 'gate --help says what --staging does' has "$(cli gate --help)" '--staging   ends 1 as well while an issue the release made where it ran before production'

# --- the gate with --wait
fresh
printf 'early\nearly\nclean\n' >"$ROOT/state/health"
out=$(cli gate --release r1 --wait 2>"$ROOT/err")
check 'early, early, clean ends 0' same "$?" 0
check 'it asked three times' same "$(calls 'GET /api/v1/releases')" 3
check 'it says it is clean' has "$out" 'Clean:'
check 'and said once how long is left' same "$(grep -c 'clean so far: 14 more minutes' "$ROOT/err")" 1
fresh
printf 'early\nbroken\n' >"$ROOT/state/health"
out=$(cli gate --release r1 --wait 2>"$ROOT/err")
check 'early, then broken ends 1' same "$?" 1
check 'it prints the broken words' has "$out" 'Not clean:'
fresh
printf 'unheard\nunheard\nearly\nclean\n' >"$ROOT/state/health"
check 'unheard, then heard, then clean ends 0' same "$(code_of cli gate --release r1 --wait)" 0
fresh
printf 'unheard\n' >"$ROOT/state/health"
start=$SECONDS
out=$(EVERY_NOW=1 UNHEARD_NOW=2 cli gate --release r1 --wait 2>"$ROOT/err")
got=$?
check 'unheard for good ends 4' same "$got" 4
check 'after about the time given' [ $((SECONDS - start)) -ge 2 ]
check 'and not much longer' [ $((SECONDS - start)) -le 8 ]
check 'it says what it waited for' has "$(cat "$ROOT/err")" 'nothing was heard from r1 in 2 seconds'
check 'and prints the service'"'"'s words' has "$out" 'Errors has not heard r1'
fresh
touch "$ROOT/state/down"
out=$(URL_NOW='http://127.0.0.1:1' cli gate --release r1 --wait 2>&1)
check 'a network failure in --wait ends 3' same "$?" 3
check 'after five tries' same "$(printf '%s\n' "$out" | grep -c 'asking again')" 4
check 'with a clear line' has "$out" 'could not reach http://127.0.0.1:1'
out=$(cli gate --release r1 --wait 2>&1)
check 'a service that answers 503 is tried five times too' same "$(printf '%s\n' "$out" | grep -c 'asking again')" 4
check 'then ends 3' same "$(code_of cli gate --release r1 --wait)" 3
check 'without --wait it is tried once' same "$(rm -f "$ROOT/state/requests"; cli gate --release r1 >/dev/null 2>&1; calls 'GET /api/v1/releases')" 1
rm "$ROOT/state/down"
check 'a refusal in --wait is not tried again' same "$(KEY_NOW='ak_other00000000001.secret-secret' code_of cli gate --release r1 --wait)" 3
check 'a bad MYBEAST_ERRORS_GATE_EVERY ends 2' same "$(EVERY_NOW=soon code_of cli gate --release r1)" 2

# --- a release: live, with the packages it runs
LOCKS="$HERE/locks"
app="$ROOT/app" # a Laravel app's folder: composer.lock and its front end's package-lock.json side by side
mkdir -p "$app" "$ROOT/empty" "$ROOT/broken" "$ROOT/min" "$ROOT/big" "$ROOT/long"
cp "$LOCKS/composer/composer.json" "$LOCKS/composer/composer.lock" "$LOCKS/npm/package-lock.json" "$app/"
inapp() { (cd "$app" && cli "$@"); }
body() { tail -1 "$ROOT/state/releases"; } # the last body a release's call sent
alone='{"version":"1.4.2","environment":"production"}'

fresh
out=$(KEY_NOW=$SECRET inapp release --release 1.4.2 2>"$ROOT/err")
check 'release ends 0' same "$?" 0
check 'it says what it read' has "$out" '11 package(s) from composer.lock and package-lock.json.'
check 'that the release is live, and who is told' has "$out" '1.4.2 is live in production; 2 person(s) to be told an issue is fixed.'
check 'and what changed, as the SDK says it' has "$out" 'Packages: 4 changed since 1.4.1 (2 up, 1 down, 1 added; 1 a major step).'
check 'nothing on the error output' same "$(cat "$ROOT/err")" ''
check 'one call, at its place' same "$(last)" 'POST /api/v1/releases ?'
check 'in JSON' same "$(cat "$ROOT/state/content-type")" 'application/json'
b=$(body)
check 'the release and its environment first' has "$b" '{"version":"1.4.2","environment":"production","packages":{"composer":['
check 'what the app asks for is direct' has "$b" '{"name":"guzzlehttp\/guzzle","version":"7.9.2","direct":true}'
check 'a branch with its commit' has "$b" '{"name":"acme\/private-lib","version":"dev-main 0123456","direct":true}'
check 'what it does not ask for is not' has "$b" '{"name":"psr\/log","version":"3.0.2"}'
check 'the front end too' has "$b" '"npm":[{"name":"asynckit","version":"0.4.0"},{"name":"axios","version":"1.7.2","direct":true}'
check 'no development package by default' lacks "$b" 'phpunit'
check 'nor the front end'"'"'s' lacks "$b" 'vite'
check 'nor a list of the lists holding them' lacks "$b" '"dev"'
check 'never where a package came from' lacks "$b" '://'
check 'nor the token in its address' lacks "$b" 'ci-token'
check 'nor a whole commit' lacks "$b" '0123456789abcdef'
check 'the secret is on no command line and in no log' lacks "$(cat "$ROOT/server.log")" "$SECRET"
check 'a dry run sends nothing and prints the same body' same "$(KEY_NOW='' inapp release --release 1.4.2 --dry-run 2>/dev/null)" "$b"
check 'and says what it read beside it' has "$(KEY_NOW='' inapp release --release 1.4.2 --dry-run 2>&1 >/dev/null)" '11 package(s) from composer.lock and package-lock.json.'
check 'it asked nothing more' same "$(calls 'POST /api/v1/releases')" 1

KEY_NOW=$SECRET inapp release --release 1.4.2 --dev >/dev/null 2>&1
b=$(body)
check '--dev: the development ones, marked' has "$b" '{"name":"phpunit\/phpunit","version":"11.5.0","direct":true,"dev":true}'
check 'the front end'"'"'s too' has "$b" '{"name":"vite","version":"5.4.0","direct":true,"dev":true}'
check 'and which lists hold them' has "$b" '],"dev":["composer","npm"]}}'
check '--dev says how many' has "$(KEY_NOW='' inapp release --release 1.4.2 --dev --dry-run 2>&1 >/dev/null)" '16 package(s) from composer.lock and package-lock.json.'

# Every kind of lock reads alike: one front end in each.
KEY_NOW=$SECRET cli release --release 1.4.2 --lock "$LOCKS/npm/package-lock.json" >/dev/null 2>&1
front=$(body)
check 'a lock named by its path, from anywhere' has "$front" '{"version":"1.4.2","environment":"production","packages":{"npm":[{"name":"asynckit"'
KEY_NOW=$SECRET cli release --release 1.4.2 --lock "$LOCKS/npm/package-lock.json" --dev >/dev/null 2>&1
frontdev=$(body)
for kind in npm1/package-lock.json pnpm5/pnpm-lock.yaml pnpm6/pnpm-lock.yaml pnpm9/pnpm-lock.yaml yarn1/yarn.lock berry/yarn.lock; do
    KEY_NOW=$SECRET cli release --release 1.4.2 --lock "$LOCKS/$kind" >/dev/null 2>&1
    check "$kind reads as package-lock.json does" same "$(body)" "$front"
    KEY_NOW=$SECRET cli release --release 1.4.2 --lock "$LOCKS/$kind" --dev >/dev/null 2>&1
    check "$kind with --dev too" same "$(body)" "$frontdev"
done
php -r 'echo json_encode(json_decode(file_get_contents($argv[1])));' "$LOCKS/npm/package-lock.json" >"$ROOT/min/package-lock.json"
check 'a lock on one line reads as the same' same "$(cd "$ROOT/min" && KEY_NOW=$SECRET cli release --release 1.4.2 >/dev/null 2>&1; body)" "$front"
(cd "$app" && KEY_NOW=$SECRET cli release --release=1.4.2 --lock=package-lock.json --env=staging >/dev/null 2>&1)
check '--name=value, and a lock named in this folder' same "$(body)" "${front/production/staging}"

# A lock that can't be read is said and left out; the release goes all the same.
printf 'not a lock\n' >"$ROOT/broken/package-lock.json"
out=$(KEY_NOW=$SECRET cli release --release 1.4.2 --lock "$ROOT/broken/package-lock.json" 2>&1)
check 'a lock that is not JSON ends 0' same "$?" 0
check 'it is said' has "$out" "mybeast-errors: $ROOT/broken/package-lock.json: is not JSON"
check 'and the release goes without packages' has "$out" 'No lock file read: the release goes without its packages.'
check 'still live' has "$out" '1.4.2 is live in production'
check 'with no list' same "$(body)" "$alone"
head -c 900 "$LOCKS/npm/package-lock.json" >"$ROOT/broken/package-lock.json"
check 'nor half of one' has "$(KEY_NOW=$SECRET cli release --release 1.4.2 --lock "$ROOT/broken/package-lock.json" 2>&1)" 'package-lock.json: is not JSON'
printf '{"name": "x", "lockfileVersion": 2}' >"$ROOT/broken/composer.lock"
check 'a lock of another kind' has "$(KEY_NOW=$SECRET cli release --release 1.4.2 --lock "$ROOT/broken/composer.lock" 2>&1)" 'composer.lock: has no "packages": not a composer.lock'
out=$(KEY_NOW=$SECRET cli release --release 1.4.2 --lock "$ROOT/none/yarn.lock" --lock "$LOCKS/npm/package-lock.json" --lock Gemfile.lock 2>&1)
check 'one that is not there' has "$out" "mybeast-errors: $ROOT/none/yarn.lock: cannot be read"
check 'one this does not read' has "$out" 'mybeast-errors: Gemfile.lock: not a lock file this reads (composer.lock, package-lock.json, pnpm-lock.yaml, yarn.lock)'
check 'and the others still go' same "$(body)" "$front"
out=$(cd "$ROOT/empty" && KEY_NOW=$SECRET cli release --release 1.4.2 2>&1)
check 'no lock here: still 0' same "$?" 0
check 'and said' has "$out" 'No lock file read: the release goes without its packages.'
check 'live without a list' same "$(body)" "$alone"
out=$(KEY_NOW=$SECRET inapp release --release 1.4.2 --no-packages 2>&1)
check '--no-packages reads no lock' lacks "$out" 'package(s) from'
check 'sends none' same "$(body)" "$alone"
check 'and an answer without them says nothing of them' lacks "$out" 'Packages:'

# Bounded as the service takes it: the app's own first.
php -r '$p = ["" => ["name" => "big", "dependencies" => ["pkg-5099" => "1.0.0"]]];
    for ($i = 0; $i < 5100; $i++) { $p["node_modules/pkg-$i"] = ["version" => "1.0.0"]; }
    echo json_encode(["name" => "big", "lockfileVersion" => 3, "packages" => $p], JSON_PRETTY_PRINT);' >"$ROOT/big/package-lock.json"
out=$(cd "$ROOT/big" && KEY_NOW=$SECRET cli release --release 1.4.2 2>&1)
check 'more than 5,000: the first ones' has "$out" '5000 package(s) from package-lock.json - the first 5000: the service takes no more.'
b=$(body)
check 'it says it is cut' has "$b" '],"cut":true}}'
check '5,000 of them' same "$(printf '%s' "$b" | grep -o '"name"' | wc -l | tr -d ' ')" 5000
check 'the one the app asks for among them' has "$b" '{"name":"pkg-5099","version":"1.0.0","direct":true}'
php -r '$p = [];
    for ($i = 0; $i < 4000; $i++) { $p["node_modules/n$i-".str_repeat("x", 200)] = ["version" => "1.0.0-".str_repeat("a", 58)]; }
    echo json_encode(["lockfileVersion" => 3, "packages" => $p]);' >"$ROOT/long/package-lock.json"
(cd "$ROOT/long" && KEY_NOW=$SECRET cli release --release 1.4.2 >/dev/null 2>&1)
b=$(body)
check 'what fits in a megabyte, whatever their names' same "$([ ${#b} -lt 950100 ] && [ ${#b} -gt 940000 ] && echo yes)" yes
check 'and says so' has "$b" '],"cut":true}}'

# A list the service, or what stands before it, does not take: said, and the release goes without it.
fresh
touch "$ROOT/state/refuse-list"
out=$(KEY_NOW=$SECRET inapp release --release 1.4.2 2>&1)
check 'a list refused still ends 0' same "$?" 0
check 'in the service'"'"'s words' has "$out" 'mybeast-errors: the service took no package list (`packages.npm[0]`: a name is 1-214 letters, digits and @ / . _ ~ * ! + -.); the release goes without it'
check 'asked again without it' same "$(calls 'POST /api/v1/releases')" 2
check 'the second time with no list' same "$(body)" "$alone"
check 'and is live' has "$out" '1.4.2 is live in production'
fresh
touch "$ROOT/state/too-big"
out=$(KEY_NOW=$SECRET inapp release --release 1.4.2 2>&1)
check 'a 413 from before the service: 0' same "$?" 0
check 'said in a line' has "$out" 'mybeast-errors: the service took no package list (it answered 413); the release goes without it'
check 'never its page' lacks "$out" 'html'
check 'without the list' same "$(body)" "$alone"
fresh
touch "$ROOT/state/refuse-other"
out=$(KEY_NOW=$SECRET inapp release --release 1.4.2 2>&1)
check 'any other refusal ends 3' same "$?" 3
check 'in its words' has "$out" 'mybeast-errors: The version format is invalid.'
check 'asked once' same "$(calls 'POST /api/v1/releases')" 1
fresh
touch "$ROOT/state/ended"
check 'an ended subscription ends 3' same "$(KEY_NOW=$SECRET code_of inapp release --release 1.4.2)" 3

# What the service made of the list, each way it says it.
fresh
said() { printf '%s' "$1" >"$ROOT/state/said"; KEY_NOW=$SECRET inapp release --release 1.4.2 2>&1 | grep '^Packages:'; }
check 'sent before' same "$(said '{"first":false}')" 'Packages: this release sent its list here before; that one stays.'
check 'the first' same "$(said '{"before":null}')" 'Packages: the first list here, nothing to compare with yet.'
check 'not comparable' same "$(said '{"compared":false}')" 'Packages: 1.4.1, live before it, sent no list of the same kind: nothing compared.'
check 'none changed' same "$(said '{"changed":0}')" 'Packages: none changed since 1.4.1.'
check 'the rest' same "$(said '{"changed":3,"up":0,"down":0,"added":0,"removed":2,"other":1,"major":0}')" 'Packages: 3 changed since 1.4.1 (2 removed, 1 otherwise).'
rm "$ROOT/state/said"

# --json, the keys and what it is called with.
fresh
out=$(KEY_NOW=$SECRET inapp release --release 1.4.2 --json 2>"$ROOT/err")
check '--json prints the answer as it came' same "$(printf '%s' "$out" | head -c 60)" '{"version":"1.4.2","environment":"production","notified":2,"'
check 'one line of it' same "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" 1
check 'what it read beside it' has "$(cat "$ROOT/err")" '11 package(s) from composer.lock and package-lock.json.'
fresh
out=$(inapp release --release 1.4.2 2>&1)
check 'an agent key is refused here' has "$out" "mybeast-errors: a release needs the project's server secret (sk_….…, MYBEAST_ERRORS_SECRET), not an agent key"
check 'that ends 2' same "$(code_of inapp release --release 1.4.2)" 2
check 'and asks nothing' absent "$ROOT/state/requests"
check 'MYBEAST_ERRORS_SECRET is read, as the SDKs read it' same "$(KEY_NOW='' SECRET_NOW=$SECRET code_of inapp release --release 1.4.2)" 0
check 'before MYBEAST_ERRORS_KEY' same "$(SECRET_NOW=$SECRET code_of inapp release --release 1.4.2)" 0
check 'no secret at all' has "$(KEY_NOW='' inapp release --release 1.4.2 2>&1)" 'MYBEAST_ERRORS_SECRET is not set'
check 'no release ends 2' same "$(KEY_NOW=$SECRET code_of inapp release)" 2
check 'and says how to give one' has "$(KEY_NOW=$SECRET inapp release 2>&1)" 'release needs --release VERSION (or MYBEAST_ERRORS_RELEASE)'
RELEASE_NOW=2.0.0 KEY_NOW=$SECRET inapp release --no-packages >/dev/null 2>&1
check 'MYBEAST_ERRORS_RELEASE names it' same "$(body)" '{"version":"2.0.0","environment":"production"}'
check 'a release the service would refuse ends 2' same "$(KEY_NOW=$SECRET code_of inapp release --release 'a b')" 2
check 'an environment too' same "$(KEY_NOW=$SECRET code_of inapp release --release 1.4.2 --env Production)" 2
check '--no-packages with --dev is a wrong call' same "$(KEY_NOW=$SECRET code_of inapp release --release 1.4.2 --no-packages --dev)" 2
check 'an option it does not take' same "$(KEY_NOW=$SECRET code_of inapp release --release 1.4.2 --tab inbox)" 2

# --- what a person sees when it goes wrong
fresh
out=$(KEY_NOW='ak_other00000000001.secret-secret' cli issues 2>&1)
check 'a refused key ends 3' same "$?" 3
check 'and says so' has "$out" 'the key was refused'
touch "$ROOT/state/ended"
check 'an ended subscription is still read' same "$(code_of cli issues)" 0
out=$(cli resolve "$ID" 2>&1)
check 'and changes nothing: that ends 3' same "$?" 3
check 'in the service'"'"'s words' same "$out" "mybeast-errors: Shop's subscription ended on 29.10.2026: nothing new is taken in or added. Renew it at My Beast."
rm "$ROOT/state/ended"
touch "$ROOT/state/down"
out=$(cli status 2>&1)
check 'a service that is down ends 3' same "$?" 3
check 'and says what it answered' has "$out" 'answered 503: down for the test'
rm "$ROOT/state/down"
out=$(URL_NOW='http://127.0.0.1:1' cli status 2>&1)
check 'no answer at all ends 3' same "$?" 3
check 'with a clear line' has "$out" 'could not reach http://127.0.0.1:1'
check 'a refused key in JSON too' has "$(KEY_NOW='ak_other00000000001.secret-secret' cli issues --json 2>&1)" 'the key was refused'

# --- settings
check 'no key' has "$(KEY_NOW='' cli status 2>&1)" 'MYBEAST_ERRORS_KEY is not set'
check 'no key ends 2' same "$(KEY_NOW='' code_of cli status)" 2
check 'not a key' has "$(KEY_NOW='st_x.y' cli status 2>&1)" 'does not look like an agent key'
check 'plain http elsewhere' has "$(URL_NOW='http://example.com' cli status 2>&1)" 'must be https://'
# Plain http only to this machine or a .test name: the host ends at a port, a / or the end of the address (until
# 10.12.2026 http://localhost.example.com, http://127.0.0.1.example.com and http://shop.test.example.com passed). What
# need not reach the stand-in goes through a proxy that is not there: should the rule let one by, nothing leaves.
nowhere() { http_proxy='http://127.0.0.1:1' no_proxy='' NO_PROXY='' cli "$@"; }
for url in "http://localhost:$PORT" "http://localhost:$PORT/"; do
    check "plain http to $url" has "$(URL_NOW=$url cli status 2>&1)" 'Connected to acme/shop'
done
# A .localhost name is this machine's, but curl must find it: a newer one answers it itself (8.5 does), Ubuntu 22.04's
# 7.81 asks the resolver, which in a container knows no such name (curl's 6, "Could not resolve host"). There the rule
# must still let the address by, and the command say it could not reach it. Asked on port 1, not the stand-in's.
named='Connected to acme/shop'
curl --silent --output /dev/null --max-time 10 'http://app.localhost:1/'
[ $? != 6 ] || named='could not reach'
check "plain http to http://app.localhost:$PORT" has "$(URL_NOW="http://app.localhost:$PORT" cli status 2>&1)" "$named"
for url in http://localhost http://localhost/errors "http://127.0.0.1:$PORT/errors" http://127.0.0.1 \
    http://app.localhost/errors http://shop.test http://shop.test:8000 http://my_shop.test/errors; do
    check "plain http to $url" has "$(URL_NOW=$url nowhere status 2>&1)" 'could not reach'
done
for url in http://localhost.example.com http://127.0.0.1.example.com http://shop.test.example.com \
    http://localhost.example.com:8000/errors http://app.localhost.example.com http://localhost@example.com \
    http://localhost:8000@example.com/errors http://example.com/shop.test http://example.com/app.localhost; do
    check "plain http to $url is refused" has "$(URL_NOW=$url nowhere status 2>&1)" 'must be https://'
    check "and ends 2" same "$(URL_NOW=$url code_of nowhere status)" 2
done
conf="$ROOT/errors.env"
printf '# mine\nMYBEAST_ERRORS_URL="http://127.0.0.1:%s"\nexport MYBEAST_ERRORS_KEY=%s\n' "$PORT" "$KEY" >"$conf"
chmod 600 "$conf"
cfg() { env -u MYBEAST_ERRORS_KEY -u MYBEAST_ERRORS_URL HOME="$ROOT/home" MYBEAST_ERRORS_CONFIG="$conf" /bin/bash "$CLI" "$@"; }
check 'a config file of mode 600 is read' has "$(cfg status 2>&1)" 'Connected to acme/shop'
chmod 644 "$conf"
out=$(cfg status 2>&1)
check 'a file others can read is refused' has "$out" "$conf can be read by others: chmod 600 $conf"
check 'and ends 2' same "$(code_of cfg status)" 2
chmod 640 "$conf"
check 'a file the group can read too' has "$(cfg status 2>&1)" 'can be read by others'
chmod 600 "$conf"
printf 'MYBEAST_ERRORS_KEY=%s\nMYBEAST_ERRORS_URL=http://127.0.0.1:%s\n$(touch %s/ran)\n' "$KEY" "$PORT" "$ROOT" >"$conf"
cfg status >/dev/null 2>&1
check 'a config file is never run' absent "$ROOT/ran"
check 'the environment wins over the file' has "$(HOME="$ROOT/home" MYBEAST_ERRORS_CONFIG="$conf" MYBEAST_ERRORS_KEY=$SECRET /bin/bash "$CLI" status 2>&1)" 'with a server secret'
check 'the default URL is the product'"'"'s' has "$(grep -c 'https://services.my-beast.com/errors' "$CLI")" 2

# --- the command itself
check 'no command shows the usage' has "$(cli 2>&1)" 'mybeast-errors gate --release V'
check 'help too' has "$(cli help)" 'mybeast-errors issues'
check '--version' same "$(cli --version)" 'mybeast-errors 1'
check 'each command has its own --help' has "$(cli gate --help)" '--wait'
check 'release'"'"'s too' has "$(cli release --help)" '--dry-run'
check 'the usage names it' has "$(cli help)" 'mybeast-errors release --release V'
for c in status issues show resolve reopen snooze note gate release; do
    check "$c --help ends 0" same "$(code_of cli "$c" --help)" 0
done
check 'an unknown command ends 2' same "$(code_of cli fly)" 2
check 'and says what is wrong in one line' same "$(cli fly 2>&1)" 'mybeast-errors: unknown command fly (see mybeast-errors help)'
check 'nothing was asked for any of these wrong calls' same "$(fresh; cli fly >/dev/null 2>&1; cli resolve >/dev/null 2>&1; cli gate >/dev/null 2>&1; ls "$ROOT/state" | grep -c requests)" 0

# --- the key never goes on a command line
check 'curl is never given the key as an argument' same "$(grep -E 'curl .*\$\{?(KEY|MYBEAST_ERRORS_KEY)' "$CLI" | grep -vc 'printf')" 0
check 'it goes to curl on its standard input' has "$(cat "$CLI")" "printf 'header = \"Authorization: Bearer %s\"\\n' \"\$KEY\" |"

printf '%s passed, %s failed\n' "$PASSED" "$FAILED"
[ "$FAILED" = 0 ]
