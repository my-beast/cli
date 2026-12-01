#!/usr/bin/env bash
# The CLI's tests: mybeast-errors against a stand-in of the service's API (tests/fake-service.php, php -S), which
# answers each endpoint of handover/errors-revisit/API.md in JSON and in plain text and writes down what it was sent.
# Run it with the bash the CLI must work with: `/bin/bash tests/run.sh` (3.2 on macOS).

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
    env -u MYBEAST_ERRORS_KEY -u MYBEAST_ERRORS_URL HOME="$ROOT/home" MYBEAST_ERRORS_CONFIG="$ROOT/none" \
        MYBEAST_ERRORS_GATE_EVERY="${EVERY_NOW-0}" MYBEAST_ERRORS_GATE_UNHEARD="${UNHEARD_NOW-600}" \
        MYBEAST_ERRORS_URL="${URL_NOW-http://127.0.0.1:$PORT}" MYBEAST_ERRORS_KEY="${KEY_NOW-$KEY}" /bin/bash "$CLI" "$@"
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
check 'it says who and with what key' has "$out" 'Connected to qplet/manage with an agent key.'
check 'and prints the environments' has "$out" 'production (production): heard 2026-12-01T16:59:02Z'
check 'never its own first line' lacks "$out" 'connected qplet'
check 'asked for plain text' same "$(cat "$ROOT/state/accept")" 'text/plain'
check 'at the right place' same "$(last)" 'GET /api/v1/me ?'
check 'a server secret may ask too' has "$(KEY_NOW=$SECRET cli status 2>&1)" 'Connected to qplet/manage with a server secret: it reads, and asks the gate.'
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

# --- what a person sees when it goes wrong
fresh
out=$(KEY_NOW='ak_other00000000001.secret-secret' cli issues 2>&1)
check 'a refused key ends 3' same "$?" 3
check 'and says so' has "$out" 'the key was refused'
touch "$ROOT/state/ended"
check 'an ended subscription is still read' same "$(code_of cli issues)" 0
out=$(cli resolve "$ID" 2>&1)
check 'and changes nothing: that ends 3' same "$?" 3
check 'in the service'"'"'s words' same "$out" "mybeast-errors: Manage's subscription ended on 29.10.2026: nothing new is taken in or added. Renew it at My Beast."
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
conf="$ROOT/errors.env"
printf '# mine\nMYBEAST_ERRORS_URL="http://127.0.0.1:%s"\nexport MYBEAST_ERRORS_KEY=%s\n' "$PORT" "$KEY" >"$conf"
chmod 600 "$conf"
cfg() { env -u MYBEAST_ERRORS_KEY -u MYBEAST_ERRORS_URL HOME="$ROOT/home" MYBEAST_ERRORS_CONFIG="$conf" /bin/bash "$CLI" "$@"; }
check 'a config file of mode 600 is read' has "$(cfg status 2>&1)" 'Connected to qplet/manage'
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
for c in status issues show resolve reopen snooze note gate; do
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
