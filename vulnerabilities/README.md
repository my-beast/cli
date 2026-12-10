# mybeast-vulnerabilities

Sends an app's lock files and its images' system packages to My Beast Vulnerabilities
(`services.my-beast.com/vulnerabilities`) from its deploy script or CI, and prints what is open there. The service reads
the files and keeps only each package's name, version, licence and whether it is direct or for development - never the
files - and matches them against OSV's public advisories itself: the list of what the app runs goes nowhere else. Bash
and curl, nothing else; bash 3.2 (macOS's own) and up - and docker, for an image read where it was built.

```bash
curl -fsSLo ~/.local/bin/mybeast-vulnerabilities https://github.com/my-beast/cli/releases/latest/download/mybeast-vulnerabilities
chmod +x ~/.local/bin/mybeast-vulnerabilities   # anywhere on your PATH; checking the download: ../README.md
```

## Settings

`MYBEAST_VULNERABILITIES_URL` (production `https://services.my-beast.com/vulnerabilities`, locally
`http://localhost:8024/vulnerabilities`) and `MYBEAST_VULNERABILITIES_SECRET` (a server key: the project's Settings →
Keys, shown once; or the one id put in Secrets - `_KEY` is read too), exported or in
`~/.config/mybeast/vulnerabilities.env` (`MYBEAST_VULNERABILITIES_CONFIG` names another file). The file is read, never
sourced, and refused when others can read it (`chmod 600`). The secret goes to curl on its standard input, never on its
command line.

## Use

From the app's folder (its git checkout says the commit; in CI without one, `GITHUB_SHA` or `CI_COMMIT_SHA`):

```bash
mybeast-vulnerabilities push --app shop --env production
mybeast-vulnerabilities push --app my-beast --env production --lock backend/composer.lock --lock frontend/package-lock.json
mybeast-vulnerabilities push --app shop --env staging --fail-on high      # CI: 1 while a high or critical is open
mybeast-vulnerabilities push --app shop --env production --image web=registry.example.com/shop/web:1.4.0 --image worker=registry.example.com/shop/worker:1.4.0
mybeast-vulnerabilities status --app shop --env production                # what is open now, without pushing
```

- **Which files:** without `--lock`, the `composer.lock` and `package-lock.json` of this folder. Each `composer.lock`
  goes with the `composer.json` beside it, which says what the app asks for itself ("direct"). `package-lock.json` is
  read in its versions 2 and 3 (npm 7 and later). yarn and pnpm are not read yet.
- **Images** (`--image NAME=IMAGE`, up to 10, each named as the app calls it: web, worker): an Alpine image on this
  machine, read without running anything in it. A container is made of it and never started (`docker create
  --pull=never`), apk's database (`/lib/apk/db/installed`) and `/etc/os-release` are copied out of it (`docker cp`),
  and the container is removed with the volumes docker made for it (an image that declares a `VOLUME` gets one); the
  CLI never pulls, so build or pull the image first. Of its settings only `PHP_VERSION` and `NODE_VERSION` are read
  (`docker image inspect`), which the service checks against php.net's and nodejs.org's releases - never another,
  which may hold secrets. Its digest goes along when a registry knows it: the one the reference names, else the one of
  the reference's own repository (as docker names it: `nginx` is `docker.io/library/nginx`), else the only one - none
  when that leaves it unclear. The image's build must keep `/lib/apk/db/installed`: a Dockerfile that takes apk out
  with `rm -rf /lib/apk` leaves nothing that says what it runs, and the push is refused. Where there is no docker,
  `--image web=FOLDER` reads the same from a folder: `installed`, `os-release` and, if it is there, `env` (of which
  those two lines alone are read). A folder is read so when it holds `installed` or `os-release`, or when no image of
  that name is on the machine: `--image app=myapp` beside a folder called `myapp` still reads the image. Only Alpine
  is read yet: an image of another system is refused before anything is sent.
- **Lock files and images in one push:** a push is the whole picture of what runs, so an image left out of a push takes
  its findings with it, as a lock file does. With `--image` and no `--lock`, the lock files of this folder go too; with
  neither there, the images alone.
- **A push replaces** what runs in that app and environment; the service keeps the last 20 pushes. A finding gone at
  a later push is fixed by itself.
- **What it prints:** the packages taken and where from, what is new and fixed since the last push, each open finding
  on a line (worst first, with the version that fixes it, and the image that holds it), what to upgrade first (an
  image's: `apk upgrade --no-cache …`, for its Dockerfile), an image's PHP or Node.js that is behind on security or
  on a branch whose security fixes end, and the app's page.
- **Exit codes:** 0 sent; 1 a finding at `--fail-on` or worse is open; 2 its own refusals (a bad option, no lock file,
  an image it cannot read, no settings); 3 the service did not take it (down, a refused secret, a file it cannot
  read). In a deploy script that must never stop for it, add `|| true`.

## Try it

```bash
export MYBEAST_VULNERABILITIES_URL=https://services.my-beast.com/vulnerabilities MYBEAST_VULNERABILITIES_SECRET=sk_…
cd examples/pinned-app     # an app pinned to versions with advisories
../../mybeast-vulnerabilities push --app pinned --env staging --fail-on high
```

## Tests

```bash
/bin/bash tests/run.sh
```

They run the CLI against `tests/fake-service.php` (a stand-in of the API on `php -S`) in a throwaway git checkout laid
out both ways an app may be (lock files at the top, or in backend/ and frontend/): what it sends (fields, each file
byte for byte, its `composer.json`), both layouts, `--fail-on`, `status`, the secret kept off curl's command line,
refusals and their exit codes, the service down, the config file, a commit from CI. Images run against
`tests/fake-docker`, a stand-in for docker on the PATH that refuses to pull or run anything: what is copied out and
sent, that no other setting of an image leaves, that every container made is removed, the digest of the image's own
repository, a folder instead of docker, and each refusal (no apk database, not Alpine, not here, no docker, no
daemon).
