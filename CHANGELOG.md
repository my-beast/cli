# Changelog

## 0.4.0 - 2026-12-26

- `mybeast-vulnerabilities push --image NAME=IMAGE` (mybeast-vulnerabilities 2): an app's images go with its lock
  files - up to 10, each named as the app calls it. Of an Alpine image on the machine it sends apk's database and
  `/etc/os-release`, copied out without running it (`docker create --pull=never`, `docker cp`, the container and the
  volumes docker made for it removed at once and on any exit; it never pulls), its registry digest (the reference's
  own repository's), and its `PHP_VERSION` and `NODE_VERSION`, none of its other settings. `--image NAME=FOLDER` reads
  the same from saved files where there is no docker (a folder that holds them, or any folder when no image has that
  name). An image it cannot read stops the push (exit 2): its build must keep `/lib/apk/db/installed`. What it prints
  names the images, and what the service says of an image's PHP or Node.js shows even when nothing is open. See
  `vulnerabilities/README.md`.
- `mybeast-errors`: read and triage a project's issues, and ask whether a release is clean. See `errors/README.md`.
- `mybeast-errors release`: says a release is live in an environment, with the packages it runs - names and
  versions from `composer.lock` and the front end's `package-lock.json`, `pnpm-lock.yaml` or `yarn.lock` (Yarn 1 and
  2+), what the app asks for itself marked, development packages only with `--dev` -, so an issue it brings names
  the packages it changed. For any app, a Node one too; read with grep and awk as `mybeast/errors-laravel` reads
  them. Takes the server secret from `MYBEAST_ERRORS_SECRET`, as the SDKs do. `--dry-run` shows what would go.
- `mybeast-errors gate --staging`: the gate ends 1 as well while an issue the release made where it ran before
  production (staging) is still open there and production never had it, whatever `--env` is asked about. The answer
  lists them under "Before production", with how much that environment heard of the release.
- `mybeast-deploy job`: when its environment was renamed at My Beast and its line still says the old name, the job
  refuses the rollback it is handed, so the page says at once why it does not run. Before, the page waited for it until
  its ten minutes were over.
- `mybeast-deploy` keeps back more of the secrets on a command line (mybeast-deploy 4). Until now it took out
  `DEPLOY_PASSWORD=…` and `--token=…`. Now also the word after a flag (`--token …`), a flag with an underscore or a dot
  in its name (`--api_token=…`, `--db.password=…`), `--auth=…`, and a name behind another one
  (`--build-arg=NPM_TOKEN=…`, `-var=db_password=…`). The command itself gets every word as it was typed. What is still
  sent: `deploy/README.md`.
- `mybeast-deploy`: a deploy whose command is longer than 4,000 letters, or holds an `Ä` or an emoji on a Mac, is
  recorded. Deploys could not take such a line, and the deploy ran unreported. Of a long one the first 4,000 letters
  are sent, never half a letter, under cron too.

## 0.3.0 - 2026-11-17

- `mybeast-translations` (1), a fourth command: an app's own words in and out of its repo with My Beast
  Translations. `push` sends every language file as it is (i18next's JSON, plain JSON, Laravel's `lang/{lang}.json`;
  as gzip when gzip is there), `pull` writes the other languages back the way the source file is written, `check`
  ends 1 for CI when a language misses keys or a text fails a check, and `status` says how the strings stand. A file
  in the repo, `.mybeast-translations`, names the source language and the files. See `translations/README.md`.

## 0.2.0 - 2026-11-14

- `mybeast-deploy job` (mybeast-deploy 3): the job behind **Roll back** on the Deploys page. Cron runs it every
  minute on the app's own server, with a key of its own (`MYBEAST_DEPLOYS_JOB_KEY`, `jk_…`). It asks Deploys whether
  someone asked to roll back, and then runs your own rollback script with `RELEASE=<a release the server keeps>` and
  reports the run. It never takes a command from the service, runs nothing Deploys was not told is starting, stops a
  script that hangs (`--timeout`), and delivers at its next run what it could not report. `--check` tries the
  settings and runs nothing. See `deploy/README.md`, "The job".
- `mybeast-deploy run`, `rollback` and `status` refuse a job key, in words, as `job` refuses a server key. The
  command they run gets neither key.
- `mybeast-deploy`: a log is not offered for ever to a deploy the service has already closed, and what sends the log
  ends with the run that started it. A control character in what the service answers is never printed.
- `examples/demo-rollback.sh` takes `--fail` and `--hang`; `examples/releases` is a folder of made-up releases for a
  local job.

## 0.1.0 - 2026-11-01

The first release.
