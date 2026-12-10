#!/usr/bin/env bash
# The CLI's tests: mybeast-vulnerabilities against a stand-in of the service's API (tests/fake-service.php, php -S), in
# a throwaway git checkout laid out both ways an app may be (lock files at the top, or in backend/ and frontend/). Run
# it with the bash the CLI must work with: `/bin/bash tests/run.sh` (3.2 on macOS).

set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
CLI="$HERE/../mybeast-vulnerabilities"
ROOT=$(mktemp -d "${TMPDIR:-/tmp}/mybeast-vulnerabilities-tests.XXXXXX")
KEY='sk_testkey000000001.secret-secret-secret-secret-secret-secret-123'
PASSED=0 FAILED=0 SERVER=

finish() {
    [ -z "$SERVER" ] || { kill "$SERVER" 2>/dev/null; wait "$SERVER" 2>/dev/null; }
    rm -rf "$ROOT"
}
trap finish EXIT

# A free port for the stand-in.
PORT=$((20000 + RANDOM % 9000))
while curl --silent --max-time 1 "http://127.0.0.1:$PORT/" >/dev/null 2>&1; do PORT=$((PORT + 1)); done
mkdir -p "$ROOT/state"
FAKE_STATE="$ROOT/state" php -S "127.0.0.1:$PORT" "$HERE/fake-service.php" >"$ROOT/server.log" 2>&1 &
SERVER=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do curl --silent --max-time 1 "http://127.0.0.1:$PORT/" >/dev/null 2>&1 && break; sleep 0.2; done

# A checkout to push from: lock files at the top, and a backend/ and frontend/ as my-beast.com has them.
REPO="$ROOT/repo"
mkdir -p "$REPO/backend" "$REPO/frontend" "$REPO/empty" && cd "$REPO" || exit 1
git init -q -b main . && git config user.name 'Anna Test' && git config user.email 'anna@example.test'
printf '{"packages": [{"name": "acme/a", "version": "1.0.0"}], "packages-dev": []}\n' >composer.lock
printf '{"require": {"acme/a": "^1.0"}}\n' >composer.json
printf '{"lockfileVersion": 3, "packages": {"": {}, "node_modules/b": {"version": "2.0.0"}}}\n' >package-lock.json
printf '{"packages": [{"name": "acme/back", "version": "3.0.0"}]}\n' >backend/composer.lock
printf '{"require": {"acme/back": "^3.0"}}\n' >backend/composer.json
printf '{"lockfileVersion": 2, "packages": {"": {}, "node_modules/front": {"version": "4.0.0"}}}\n' >"frontend/package-lock.json"
git add . && git -c commit.gpgsign=false commit -q -m 'Lock files'
SHA=$(git rev-parse HEAD)

fresh() { # a clean stand-in for the next test
    rm -rf "$ROOT/state" && mkdir -p "$ROOT/state"
}

cli() { # the CLI as a CI job runs it, with settings in the environment and no config file
    env -u MYBEAST_VULNERABILITIES_KEY -u GITHUB_SHA -u CI_COMMIT_SHA HOME="$ROOT/home" MYBEAST_VULNERABILITIES_CONFIG="$ROOT/none" \
        MYBEAST_VULNERABILITIES_URL="http://127.0.0.1:$PORT" MYBEAST_VULNERABILITIES_SECRET="$KEY" "$CLI" "$@"
}

field() { # $1 file, $2 name → a value from the stand-in's JSON record
    php -r '$d = json_decode((string) file_get_contents($argv[1]), true); $v = $d; foreach (explode(".", $argv[2]) as $k) { $v = $v[$k] ?? ""; } echo is_array($v) ? json_encode($v) : $v;' "$1" "$2"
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

# --- a push from the app's folder: the lock files there, the commit, byte for byte
fresh
out=$(cli push --app shop --env production 2>"$ROOT/err")
code=$?
check 'a push ends 0' same "$code" 0
check 'app' same "$(field "$ROOT/state/fields.json" app)" shop
check 'environment' same "$(field "$ROOT/state/fields.json" environment)" production
check 'commit' same "$(field "$ROOT/state/fields.json" commit)" "$SHA"
check 'branch' same "$(field "$ROOT/state/fields.json" branch)" main
check 'client' same "$(field "$ROOT/state/fields.json" client)" mybeast-vulnerabilities/2
check 'composer.lock as it is' same "$(cat "$ROOT/state/files/composer-0-lock")" "$(cat composer.lock)"
check 'its composer.json beside it' same "$(cat "$ROOT/state/files/composer-0-json")" "$(cat composer.json)"
check 'package-lock.json as it is' same "$(cat "$ROOT/state/files/npm-0-lock")" "$(cat package-lock.json)"
check 'under their own names' same "$(field "$ROOT/state/names.json" composer-0-lock)$(field "$ROOT/state/names.json" npm-0-lock)" 'composer.lockpackage-lock.json'
check 'and where they were read' same "$(field "$ROOT/state/fields.json" composer.0.path) $(field "$ROOT/state/fields.json" npm.0.path)" 'composer.lock package-lock.json'
check 'nothing open is said' has "$out" 'Nothing open.'
check 'what was taken' has "$out" "shop · production: 417 packages from ${SHA:0:7}, 2 lock files; 2 new, 1 fixed since the last push."
check 'and the page' has "$out" 'http://vulnerabilities.test/projects/p/apps/shop/production'

# --- my-beast.com's layout: named lock files, each composer.lock with the composer.json beside it
fresh
cli push --app my-beast --env production --lock backend/composer.lock --lock frontend/package-lock.json >/dev/null 2>"$ROOT/err"
check 'the backend lock' same "$(cat "$ROOT/state/files/composer-0-lock")" "$(cat backend/composer.lock)"
check 'with the backend composer.json' same "$(cat "$ROOT/state/files/composer-0-json")" "$(cat backend/composer.json)"
check 'the frontend lock' same "$(cat "$ROOT/state/files/npm-0-lock")" "$(cat frontend/package-lock.json)"
check 'paths as given' same "$(field "$ROOT/state/fields.json" composer.0.path) $(field "$ROOT/state/fields.json" npm.0.path)" 'backend/composer.lock frontend/package-lock.json'
check 'nothing else' same "$(ls "$ROOT/state/files" | tr '\n' ' ')" 'composer-0-json composer-0-lock npm-0-lock '

# --- what is open, and --fail-on for CI
fresh
printf '%s' '{"critical":0,"high":1,"medium":2,"low":0,"unrated":1}' >"$ROOT/state/findings.json"
printf 'HIGH      acme/http-client v2.3.0  CVE-2026-1001 (GHSA-fx01)  fixed in 2.4.1\nMEDIUM    b 2.0.0  GHSA-x  "quoted" \\ fixed in 2.0.1, through another package\n' >"$ROOT/state/report.txt"
out=$(cli push --app shop --env production 2>"$ROOT/err")
check 'without --fail-on it ends 0' same "$?" 0
check 'it counts what is open' has "$out" '4 open: 1 high, 2 medium, 1 not rated'
check 'one line each' has "$out" '  HIGH      acme/http-client v2.3.0  CVE-2026-1001 (GHSA-fx01)  fixed in 2.4.1'
check 'quotes and backslashes as they were' has "$out" '  MEDIUM    b 2.0.0  GHSA-x  "quoted" \ fixed in 2.0.1, through another package'
cli push --app shop --env production --fail-on high >/dev/null 2>"$ROOT/err"
check '--fail-on high with a high open ends 1' same "$?" 1
check 'and says why' has "$(cat "$ROOT/err")" 'a finding at high or worse is open (--fail-on high)'
cli push --app shop --env production --fail-on critical >/dev/null 2>&1
check '--fail-on critical with none critical ends 0' same "$?" 0
cli push --app shop --env production --fail-on low >/dev/null 2>&1
check '--fail-on low with a medium open ends 1' same "$?" 1
cli push --app shop --env production --fail-on severe >/dev/null 2>"$ROOT/err"
check 'an unknown severity is its own refusal' same "$?" 2

# --- status: the last push, without pushing
fresh
printf '%s' '{"critical":1,"high":0,"medium":0,"low":0,"unrated":0}' >"$ROOT/state/findings.json"
out=$(cli status --app shop --env production --fail-on high 2>"$ROOT/err")
code=$?
check 'status with a critical open and --fail-on high ends 1' same "$code" 1
check 'status says when and what' has "$out" 'shop · production: last pushed 2026-10-27T12:00:00+00:00 from abcdef1, 417 packages.'
check 'status sent nothing' same "$(grep -c '^POST' "$ROOT/state/requests" 2>/dev/null || true)" 0
cli status --app shop --env staging >/dev/null 2>"$ROOT/err"
check 'no push there yet ends 3' same "$?" 3
check 'and says so' has "$(cat "$ROOT/err")" 'shop has pushed nothing to staging yet.'

# --- the secret never on a command line: curl gets it on its standard input
fresh
mkdir -p "$ROOT/shim"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >>"%s/curl-args"\nexec "%s" "$@"\n' "$ROOT/state" "$(command -v curl)" >"$ROOT/shim/curl"
chmod +x "$ROOT/shim/curl"
PATH="$ROOT/shim:$PATH" cli push --app shop --env production >/dev/null 2>&1
check 'curl ran' [ -s "$ROOT/state/curl-args" ]
check 'without the secret in its arguments' lacks "$(cat "$ROOT/state/curl-args")" 'secret-secret'

# --- refusals: no lock file, a wrong name, a bad answer, the service down, a wrong secret
fresh
(cd "$REPO/empty" && cli push --app shop --env production >/dev/null 2>"$ROOT/err")
check 'no lock file here ends 2' same "$?" 2
check 'and says where it looked' has "$(cat "$ROOT/err")" 'no composer.lock or package-lock.json here'
check 'nothing was sent' [ ! -e "$ROOT/state/requests" ]
cli push --app shop --env production --lock yarn.lock >/dev/null 2>"$ROOT/err"
check 'a lock file it does not read' has "$(cat "$ROOT/err")" '--lock yarn.lock: no such file'
touch "$REPO/yarn.lock"
cli push --app shop --env production --lock yarn.lock >/dev/null 2>"$ROOT/err"
check 'yarn is not read yet' has "$(cat "$ROOT/err")" 'yarn and pnpm are not read yet'
rm "$REPO/yarn.lock"
cli push --app Shop --env production >/dev/null 2>"$ROOT/err"
check 'a bad app name' has "$(cat "$ROOT/err")" '--app: lower-case'
printf 'package-lock.json is lockfileVersion 1: only 2 and 3 are read.' >"$ROOT/state/refuse"
cli push --app shop --env production >/dev/null 2>"$ROOT/err"
check 'a refusal ends 3' same "$?" 3
check 'and passes on its word' has "$(cat "$ROOT/err")" '422: package-lock.json is lockfileVersion 1: only 2 and 3 are read.'
rm "$ROOT/state/refuse" && touch "$ROOT/state/down"
cli push --app shop --env production >/dev/null 2>"$ROOT/err"
check 'the service down ends 3' same "$?" 3
check 'and says it was not sent' has "$(cat "$ROOT/err")" 'not sent:'
rm "$ROOT/state/down"
env HOME="$ROOT/home" MYBEAST_VULNERABILITIES_CONFIG="$ROOT/none" MYBEAST_VULNERABILITIES_URL="http://127.0.0.1:$PORT" MYBEAST_VULNERABILITIES_SECRET='sk_wrong.wrong' \
    "$CLI" push --app shop --env production >/dev/null 2>"$ROOT/err"
check 'a wrong secret' has "$(cat "$ROOT/err")" 'the secret was refused'
env HOME="$ROOT/home" MYBEAST_VULNERABILITIES_CONFIG="$ROOT/none" MYBEAST_VULNERABILITIES_URL="http://example.com" MYBEAST_VULNERABILITIES_SECRET="$KEY" \
    "$CLI" push --app shop --env production >/dev/null 2>"$ROOT/err"
check 'plain http elsewhere is refused' has "$(cat "$ROOT/err")" 'must be https://'

# --- settings from the config file, which must be private; the _KEY name works too
fresh
mkdir -p "$ROOT/home/.config/mybeast"
printf 'MYBEAST_VULNERABILITIES_URL=http://127.0.0.1:%s\nexport MYBEAST_VULNERABILITIES_KEY="%s"\n' "$PORT" "$KEY" >"$ROOT/home/.config/mybeast/vulnerabilities.env"
chmod 644 "$ROOT/home/.config/mybeast/vulnerabilities.env"
env -u MYBEAST_VULNERABILITIES_URL -u MYBEAST_VULNERABILITIES_SECRET -u MYBEAST_VULNERABILITIES_KEY -u MYBEAST_VULNERABILITIES_CONFIG HOME="$ROOT/home" XDG_CONFIG_HOME= \
    "$CLI" push --app shop --env production >/dev/null 2>"$ROOT/err"
check 'a file others can read is refused' has "$(cat "$ROOT/err")" 'can be read by others'
chmod 600 "$ROOT/home/.config/mybeast/vulnerabilities.env"
env -u MYBEAST_VULNERABILITIES_URL -u MYBEAST_VULNERABILITIES_SECRET -u MYBEAST_VULNERABILITIES_KEY -u MYBEAST_VULNERABILITIES_CONFIG HOME="$ROOT/home" XDG_CONFIG_HOME= \
    "$CLI" push --app shop --env production >/dev/null 2>"$ROOT/err"
check 'the settings come from the file' same "$(field "$ROOT/state/fields.json" app)" shop

# --- outside a checkout: the CI's commit
fresh
cp composer.lock composer.json "$ROOT/home/"
(cd "$ROOT/home" && env GITHUB_SHA=0123456789abcdef0123456789abcdef01234567 HOME="$ROOT/home" MYBEAST_VULNERABILITIES_CONFIG="$ROOT/none" \
    MYBEAST_VULNERABILITIES_URL="http://127.0.0.1:$PORT" MYBEAST_VULNERABILITIES_SECRET="$KEY" GIT_CEILING_DIRECTORIES="$ROOT" "$CLI" push --app shop --env production >/dev/null 2>&1)
check 'the commit from CI' same "$(field "$ROOT/state/fields.json" commit)" 0123456789abcdef0123456789abcdef01234567

# --- images: a stand-in for docker (tests/fake-docker) on the PATH, its images in $FAKE/images
FAKE="$ROOT/docker"
mkdir -p "$ROOT/dockerbin" && ln -s "$HERE/fake-docker" "$ROOT/dockerbin/docker"
image() { # $1 reference, $2 its os-release, $3 its settings, $4 its RepoDigests - and an apk database unless $5 is none
    local dir="$FAKE/images/$(printf '%s' "$1" | tr '/:@' '___')"
    mkdir -p "$dir/root/etc" "$dir/root/usr/lib" "$dir/root/lib/apk/db"
    printf '%s' "$2" >"$dir/root/usr/lib/os-release"
    ln -s ../usr/lib/os-release "$dir/root/etc/os-release"
    printf '%s' "$3" >"$dir/env"
    printf '%s' "$4" >"$dir/digests"
    [ "${5:-}" = none ] || printf 'C:Q1abc=\nP:musl\nV:1.2.5-r10\nA:aarch64\no:musl\nL:MIT\n\nC:Q1def=\nP:libssl3\nV:3.5.6-r0\no:openssl\nL:Apache-2.0\n\n' >"$dir/root/lib/apk/db/installed"
}
ALPINE_22='NAME="Alpine Linux"
ID=alpine
VERSION_ID=3.22.2
PRETTY_NAME="Alpine Linux v3.22"
'
DIGEST=sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
image shop/web:1.4.0 "$ALPINE_22" $'PATH=/usr/local/sbin:/usr/local/bin\nPHP_VERSION=8.4.12\nNODE_VERSION=22.11.0\nAPP_KEY=base64:secret-in-the-image\n' "registry.example.test/shop/web@$DIGEST"$'\n'
image shop/worker:1.4.0 "${ALPINE_22//3.22/3.21}" $'PHP_VERSION=8.1.33\nDB_PASSWORD=hunter2\n' ''
image shop/stripped:1 "$ALPINE_22" '' '' none
printf '/var/www/html\n' >"$FAKE/images/shop_web_1.4.0/volumes"
printf '/data\n' >"$FAKE/images/shop_stripped_1/volumes"
image debian:13 $'PRETTY_NAME="Debian GNU/Linux 13 (trixie)"\nNAME="Debian GNU/Linux"\nID=debian\n' '' '' none
image shop/odd:1 "$ALPINE_22" $'NODE_VERSION=lts\n' ''
docker_fresh() { rm -rf "$FAKE/calls" "$FAKE/containers" "$FAKE/volumes" "$FAKE/count"; }
volumes_left() { ls "$FAKE/volumes" 2>/dev/null | wc -l | tr -d ' '; }
dcli() { PATH="$ROOT/dockerbin:$PATH" FAKE_DOCKER="$FAKE" cli "$@"; }
F="$ROOT/state/fields.json"

# Two images with the lock files: each one's database and os-release byte for byte, its name, reference, digest, PHP
# and Node.js - and nothing else of its settings; nothing in it ran, nothing was pulled, every container went.
fresh && docker_fresh
out=$(dcli push --app shop --env production --image web=shop/web:1.4.0 --image worker=shop/worker:1.4.0 2>"$ROOT/err")
check 'a push with images ends 0' same "$?" 0
check 'its name and reference' same "$(field "$F" image.0.name) $(field "$F" image.0.ref)" 'web shop/web:1.4.0'
check 'its digest at the registry' same "$(field "$F" image.0.digest)" "$DIGEST"
check 'its PHP and Node.js' same "$(field "$F" image.0.php) $(field "$F" image.0.node)" '8.4.12 22.11.0'
check "apk's database as it is" same "$(cat "$ROOT/state/files/image-0-installed")" "$(cat "$FAKE/images/shop_web_1.4.0/root/lib/apk/db/installed")"
check 'os-release through its link' same "$(cat "$ROOT/state/files/image-0-os_release")" "$(cat "$FAKE/images/shop_web_1.4.0/root/usr/lib/os-release")"
check 'under their own names' same "$(field "$ROOT/state/names.json" image-0-installed) $(field "$ROOT/state/names.json" image-0-os_release)" 'installed os-release'
check 'the second image' same "$(field "$F" image.1.name) $(field "$F" image.1.php) $(field "$F" image.1.node)" 'worker 8.1.33 '
check 'no digest for an image no registry holds' same "$(field "$F" image.1.digest)" ''
check 'no other setting of an image is sent' lacks "$(cat "$F" "$ROOT"/state/files/*)" 'secret-in-the-image'
check 'none of the other image either' lacks "$(cat "$F" "$ROOT"/state/files/*)" 'hunter2'
check 'with the lock files' same "$(ls "$ROOT/state/files" | tr '\n' ' ')" 'composer-0-json composer-0-lock image-0-installed image-0-os_release image-1-installed image-1-os_release npm-0-lock '
check 'what was taken' has "$out" "417 packages from ${SHA:0:7}, 2 lock files and images web and worker;"
check 'made without a pull' same "$(grep -c '^create --pull=never ' "$FAKE/calls")" 2
check 'nothing ran or was pulled' same "$(grep -cE '^(start|run|exec|pull|attach)' "$FAKE/calls")" 0
check 'every container made went' same "$(ls "$FAKE/containers" | wc -l | tr -d ' ')" 0
check 'with the volumes docker made for them' same "$(grep -c '^rm --force --volumes ' "$FAKE/calls")" 2
check 'none of those is left' same "$(volumes_left)" 0

# Images alone, from a folder with no lock file.
fresh && docker_fresh
out=$(cd "$REPO/empty" && dcli push --app shop --env production --image web=shop/web:1.4.0 2>"$ROOT/err")
check 'images alone end 0' same "$?" 0
check 'no lock file with them' same "$(ls "$ROOT/state/files" | tr '\n' ' ')" 'image-0-installed image-0-os_release '
check 'said so' has "$out" "417 packages from ${SHA:0:7}, image web;"

# Its files saved in a folder, where there is no docker: env read for PHP_VERSION and NODE_VERSION alone.
fresh && docker_fresh
mkdir -p "$ROOT/saved/web"
cp "$FAKE/images/shop_web_1.4.0/root/lib/apk/db/installed" "$ROOT/saved/web/installed"
printf '%s' "$ALPINE_22" >"$ROOT/saved/web/os-release"
printf 'PHP_VERSION=8.3.10\nSECRET_TOKEN=abc-token-123\n' >"$ROOT/saved/web/env"
out=$(dcli push --app shop --env production --image "web=$ROOT/saved/web/" 2>"$ROOT/err")
check 'a saved image ends 0' same "$?" 0
check 'docker was not asked' [ ! -e "$FAKE/calls" ]
check 'its files as saved' same "$(cat "$ROOT/state/files/image-0-installed")" "$(cat "$ROOT/saved/web/installed")"
check 'its PHP from its env' same "$(field "$F" image.0.php) $(field "$F" image.0.ref)" '8.3.10 '
check 'nothing else of its env' lacks "$(cat "$F")" 'abc-token'

# Refusals, each before anything is sent: no apk database, not Alpine, not here, no docker, bad names.
fresh && docker_fresh
dcli push --app shop --env production --image stripped=shop/stripped:1 >/dev/null 2>"$ROOT/err"
check 'an image without its apk database ends 2' same "$?" 2
check 'and says to keep it' has "$(cat "$ROOT/err")" "its build took apk's database out. Keep that file in the image"
check 'its container went' same "$(ls "$FAKE/containers" | wc -l | tr -d ' ')" 0
check 'and its volume, on the way out too' same "$(volumes_left)" 0
dcli push --app shop --env production --image db=debian:13 >/dev/null 2>"$ROOT/err"
check 'a Debian image ends 2' same "$?" 2
check 'Alpine only, said as the service says it' has "$(cat "$ROOT/err")" "--image db=debian:13: db runs Debian GNU/Linux 13 (trixie): only Alpine's images are read yet"
dcli push --app shop --env production --image web=shop/nowhere:1 >/dev/null 2>"$ROOT/err"
check 'an image not here ends 2' same "$?" 2
check 'and is never pulled' has "$(cat "$ROOT/err")" 'no such image here - build or pull it first (mybeast-vulnerabilities never pulls)'
check 'nothing of these was sent' [ ! -e "$ROOT/state/requests" ]
mkdir -p "$ROOT/minbin"
for tool in bash env curl mktemp cp dirname rm cat sed tail tr grep git find cut; do ln -sf "$(command -v "$tool")" "$ROOT/minbin/$tool"; done
PATH="$ROOT/minbin" cli push --app shop --env production --image web=shop/web:1.4.0 >/dev/null 2>"$ROOT/err"
check 'without docker it ends 2' same "$?" 2
check 'and says a folder will do' has "$(cat "$ROOT/err")" 'docker is needed to read an image (or a folder with its files saved'
dcli push --app shop --env production --image web >/dev/null 2>"$ROOT/err"
check 'an image with no name' has "$(cat "$ROOT/err")" '--image web: NAME=IMAGE or NAME=FOLDER'
dcli push --app shop --env production --image Web=shop/web:1.4.0 >/dev/null 2>"$ROOT/err"
check 'a bad image name' has "$(cat "$ROOT/err")" 'a name of lower-case letters'
dcli push --app shop --env production --image web=shop/web:1.4.0 --image web=shop/worker:1.4.0 >/dev/null 2>"$ROOT/err"
check 'a name twice' has "$(cat "$ROOT/err")" '--image web: named twice'
eleven=()
for n in 1 2 3 4 5 6 7 8 9 10 11; do eleven+=(--image "i$n=shop/web:1.4.0"); done
dcli push --app shop --env production "${eleven[@]}" >/dev/null 2>"$ROOT/err"
check 'eleven images' has "$(cat "$ROOT/err")" '--image: at most 10 images in a push'
dcli status --app shop --env production --image web=shop/web:1.4.0 >/dev/null 2>"$ROOT/err"
check 'status takes no image' has "$(cat "$ROOT/err")" 'status sends nothing: --image is for push'
check 'still nothing sent' [ ! -e "$ROOT/state/requests" ]

# The digest of the reference's own repository where an image was pushed to several, the one a reference names, and
# a name with a dash.
API_DIGEST=sha256:2222222222222222222222222222222222222222222222222222222222222222
PINNED=sha256:3333333333333333333333333333333333333333333333333333333333333333
image registry.example.test/shop/api:2 "$ALPINE_22" '' "mirror.example.test/shop/api@sha256:1111111111111111111111111111111111111111111111111111111111111111"$'\n'"registry.example.test/shop/api@$API_DIGEST"$'\n'
image "registry.example.test/shop/api@$PINNED" "$ALPINE_22" '' ''
fresh && docker_fresh
dcli push --app shop --env production --image early-api=registry.example.test/shop/api:2 --image "pinned=registry.example.test/shop/api@$PINNED" >/dev/null 2>"$ROOT/err"
check 'a dashed name ends 0' same "$?" 0
check 'the digest of its own repository' same "$(field "$F" image.0.name) $(field "$F" image.0.digest)" "early-api $API_DIGEST"
check 'the digest a reference names' same "$(field "$F" image.1.digest)" "$PINNED"

# No daemon to ask, and an option where an image goes: refused in their own words, nothing sent.
fresh && docker_fresh
FAKE_DOCKER_DOWN=1 dcli push --app shop --env production --image web=shop/web:1.4.0 >/dev/null 2>"$ROOT/err"
check 'no daemon ends 2' same "$?" 2
check 'and says what docker said' has "$(cat "$ROOT/err")" '--image web=shop/web:1.4.0: docker could not read it (Cannot connect to the Docker daemon'
dcli push --app shop --env production --image web=--privileged >/dev/null 2>"$ROOT/err"
check 'an option is no image' has "$(cat "$ROOT/err")" '--image web=--privileged: not an image reference'
check 'docker never saw it' lacks "$(cat "$FAKE/calls" 2>/dev/null)" 'privileged'
check 'neither was sent' [ ! -e "$ROOT/state/requests" ]

# A setting that is no version is not sent, and said.
fresh && docker_fresh
dcli push --app shop --env production --image odd=shop/odd:1 >/dev/null 2>"$ROOT/err"
check 'an odd setting is no refusal' same "$?" 0
check 'it is said' has "$(cat "$ROOT/err")" "note: odd's NODE_VERSION is no version (lts): not sent"
check 'and not sent' same "$(field "$F" image.0.node)" ''

# A container docker could not remove is said, with the command that removes it; the push still goes.
fresh && docker_fresh
FAKE_DOCKER_RM_FAILS=1 dcli push --app shop --env production --image web=shop/web:1.4.0 >/dev/null 2>"$ROOT/err"
check 'a container left is no refusal' same "$?" 0
check 'it is said, with how to remove it' has "$(cat "$ROOT/err")" 'note: docker could not remove the container c1 made to read an image: docker rm --force --volumes c1'
check 'once' same "$(grep -c 'could not remove' "$ROOT/err")" 1

# A folder holds an image's files. A folder named as an image, without them, is that image - and with no such image,
# what the folder lacks is said.
image myapp "$ALPINE_22" '' ''
mkdir -p "$REPO/named/myapp" "$REPO/named/nothere"
fresh && docker_fresh
(cd "$REPO/named" && dcli push --app shop --env production --image app=myapp) >/dev/null 2>"$ROOT/err"
check 'a folder named as an image is the image' same "$?" 0
check 'read from docker' same "$(field "$F" image.0.ref) $(grep -c '^create ' "$FAKE/calls")" 'myapp 1'
(cd "$REPO/named" && dcli push --app shop --env production --image app=nothere) >/dev/null 2>"$ROOT/err"
check 'a folder without them and no such image ends 2' same "$?" 2
check 'said as a folder' has "$(cat "$ROOT/err")" "--image app=nothere: no file installed there (the image's /lib/apk/db/installed)"

# A reference written whole finds its repository written short among those it was pushed to; with several and none
# its own no digest is sent, with one that one.
BASE_DIGEST=sha256:4444444444444444444444444444444444444444444444444444444444444444
image docker.io/library/base:3 "$ALPINE_22" '' "mirror.example.test/base@sha256:1111111111111111111111111111111111111111111111111111111111111111"$'\n'"base@$BASE_DIGEST"$'\n'
image shop/local:1 "$ALPINE_22" '' "a.example.test/x@sha256:5555555555555555555555555555555555555555555555555555555555555555"$'\n'"b.example.test/y@sha256:6666666666666666666666666666666666666666666666666666666666666666"$'\n'
image shop/tagged:1 "$ALPINE_22" '' "registry.example.test/shop/elsewhere@$BASE_DIGEST"$'\n'
fresh && docker_fresh
dcli push --app shop --env production --image base=docker.io/library/base:3 --image local=shop/local:1 --image tagged=shop/tagged:1 >/dev/null 2>"$ROOT/err"
check 'written whole ends 0' same "$?" 0
check 'the digest of its repository written short' same "$(field "$F" image.0.digest)" "$BASE_DIGEST"
check 'none of several, none its own' same "$(field "$F" image.1.digest)" ''
check 'the only one it has' same "$(field "$F" image.2.digest)" "$BASE_DIGEST"

# What the service says beside the findings - an image's PHP behind its releases - with nothing open too.
fresh
printf 'Runtimes:\n  web: PHP 8.2.36 - the newest of PHP 8.2; PHP 8.2 gets security fixes until 2026-12-31\n' >"$ROOT/state/report.txt"
out=$(cli push --app shop --env production 2>"$ROOT/err")
check 'nothing open, still' has "$out" 'Nothing open.'
check 'and its runtimes' has "$out" $'  Runtimes:\n    web: PHP 8.2.36 - the newest of PHP 8.2; PHP 8.2 gets security fixes until 2026-12-31'

printf '%s passed, %s failed\n' "$PASSED" "$FAILED"
[ "$FAILED" = 0 ]
