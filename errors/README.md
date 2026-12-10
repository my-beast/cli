# mybeast-errors

Reads and triages a project's issues in [My Beast Errors](https://services.my-beast.com/errors), says a release is
live with the packages it runs, and asks whether a release is clean. Bash, curl, grep and awk, nothing else; bash 3.2
(macOS) and up.

## Install

One file from the latest release. Put it anywhere on the `PATH`:

```bash
curl -fsSLo ~/.local/bin/mybeast-errors https://github.com/my-beast/cli/releases/latest/download/mybeast-errors
chmod +x ~/.local/bin/mybeast-errors
mybeast-errors --version
```

## Settings

The key, and where the service is, from the environment or from `~/.config/mybeast/errors.env` (readable by its
owner only; `MYBEAST_ERRORS_CONFIG` names another file):

```bash
export MYBEAST_ERRORS_KEY=ak_….…
export MYBEAST_ERRORS_URL=https://services.my-beast.com/errors   # the default; set it only for another place
```

The key is an **agent key**: make it on the project's Settings → Keys in Errors. It is shown once. An agent key reads
the project's issues and triages them; it sends no event and erases nobody. The project's **server secret**
(`sk_….…`) reads and asks the gate, so a deploy that already holds it needs no other key; it cannot triage.

A release takes the server secret: `MYBEAST_ERRORS_SECRET`, as the SDKs read it - so a deploy that runs an app with
Errors has it already -, else `MYBEAST_ERRORS_KEY`.

The key goes to curl on its standard input, never on its command line. The file is read, never run, and a file other
users can read is refused.

## Use

```bash
mybeast-errors status
mybeast-errors issues [--env production] [--tab inbox] [--search "words"] [--release V] [--new-in V] [--seen 24h] [--limit 25] [--page 1] [--json]
mybeast-errors show <issue id | reference> [--json]
mybeast-errors resolve <issue id> [--note "why"]
mybeast-errors reopen <issue id>
mybeast-errors snooze <issue id> [--hours 24]
mybeast-errors note <issue id> "text"
mybeast-errors gate --release V [--env production] [--minutes 30] [--wait] [--staging] [--json]
mybeast-errors release --release V [--env production] [--lock FILE]... [--dev] [--no-packages] [--dry-run] [--json]
```

`mybeast-errors COMMAND --help` says more about one command. The service is asked for plain text; with `--json` it is
asked for JSON, and that is printed as it came.

- **status** says who the key is: the project, and each environment with when it was last heard and its release.
- **issues** lists the inbox, the most harmful first, two lines each: the id, why it is there (`regressed`,
  `spiking`, `customers`, `new`, `fatal`), and its title and place. `--tab` is `inbox`, `new`, `regressed`,
  `snoozed`, `resolved`, `ignored` or `all`; `--search` takes words of a title or an event's reference; `--seen` is
  `1h`, `24h`, `7d` or `30d`; `--limit` is 1 to 100.

  ```bash
  mybeast-errors issues --tab regressed --seen 24h
  ```

- **show** prints one issue whole, as Markdown: what broke, where and how often; the chain of exceptions with the
  code around your app's own frames; the steps just before; what your app's own code said of the moment; what
  differs between its events; your team's notes. Its times are UTC. Give it an issue's id (a UUID) or an event's
  reference (8 hex, as in an error page or a log).

  ```bash
  mybeast-errors show 7F3A9C21
  ```

- **resolve**, **reopen**, **snooze** and **note** triage an issue and need an agent key. A resolved issue opens
  again as a regression when it happens in a newer release. Resolving never tells customers anything: that stays a
  person's choice on the issue's page. Each is in the issue's activity as the key's, by its label.

  ```bash
  mybeast-errors resolve 0197a5e2-… --note "Fixed in abc123"
  mybeast-errors snooze 0197a5e2-… --hours 72
  mybeast-errors note 0197a5e2-… "Only on the EU region"
  ```

  A note is up to 2000 characters. Put it in quotes; after `--`, it may start with a dash.

- **gate** asks whether a release is clean in an environment: the first `--minutes` (5 to 720, 30) after it went
  live there. It prints what the service says and ends with:

  | Verdict | Means | Ends |
  |---|---|---|
  | `clean` | the minutes have passed with no issue first seen in this release, none that came back in it and none known before firing far faster in it | 0 |
  | `broken` | at least one such issue, whether or not the minutes have passed | 1 |
  | `early` | nothing wrong so far, and time to go | 4 |
  | `unheard` | no app spoke at this release there since it went live: no check-in, no error | 4 |

  The watch starts when the release went live there - your deploy says so (`php artisan mybeast:errors-release`, or
  `mybeast-deploy`) - or, with no such word, when Errors first heard it. Errors does not vouch for an app it does
  not hear: a release that broke its own reporting would read as spotless. An ignored issue does not count.

  With `--wait` it asks again every 30 seconds until the verdict is clean or broken, and says how long is left once,
  then at most once a minute (on the error output). A release that is `unheard` is waited for 10 minutes, then the
  command ends 4. A call that fails is tried again, and after 5 in a row in `--wait` the command ends 3.
  `MYBEAST_ERRORS_GATE_EVERY` (seconds between asks) and `MYBEAST_ERRORS_GATE_UNHEARD` (seconds to wait for an
  unheard release) change the two; they are there for tests.

- **release** says a release is live in an environment, with the packages it runs, so the page of an issue it brings
  names the packages it changed, the ones its stack goes through first ("Release 1.4.2 changed 4 packages since
  1.4.1: guzzlehttp/guzzle 7.9.2 → 7.10.0 is in this stack; …"). Run it from the deploy, in the app's folder, once
  the release serves requests; `--release` is the release as the app's errors name it (`MYBEAST_ERRORS_RELEASE` when
  it is set), `--env` defaults to `production`.

  ```bash
  mybeast-errors release --release "$RELEASE" --env production
  ```

  It reads `composer.lock` and the first of `package-lock.json`, `npm-shrinkwrap.json`, `pnpm-lock.yaml` and
  `yarn.lock` in the folder, or the files `--lock` names (as many as you like; a package.json or composer.json beside
  each says what the app asks for itself). It sends each package's name and version, whether the app asks for it
  itself, and whether it is only for development - never where a package came from: no address, no token, no whole
  commit. What runs in production goes; `--dev` sends the development packages too, each marked - for a front end
  built from its devDependencies, as a Laravel app's often is. At most 5,000 packages, and what fits in the service's
  1 MB, the ones the app asks for first: a longer list says it was cut.
  `--dry-run` prints what would be sent and sends nothing; it needs no key.

  A lock it cannot read is said and left out, and a list the service does not take is said, and the release goes
  live without it: a deploy never stops for its packages. A Laravel app has the same in
  `php artisan mybeast:errors-release`, which sends its front end's lock whole.

## In a deploy script

Put the gate between two regions: the second goes out only when the first one's release is clean.

```bash
make release:eu
mybeast-errors release --release "$RELEASE" --env production
mybeast-errors gate --release "$RELEASE" --env production --minutes 30 --wait && make release:ru
```

If the gate ends 1, the release is broken and the script stops. If it ends 4, Errors has not heard the release (or
the 10 minutes are not over); the script stops there too, and a person looks.

A release usually runs on staging before production gets it. With `--staging` the gate also ends 1 while an issue
the release made there is still open and production never had it, whatever `--env` it is asked about:

```bash
make release:staging
mybeast-errors release --release "$RELEASE" --env staging
mybeast-errors gate --release "$RELEASE" --env staging --wait --staging && make release:production
```

The answer lists those issues under "Before production", with how much staging heard of the release ("Staging heard
14 requests of r-5: that's thin…"): few requests there prove little, so a gate that passes after them says little
too. Which environments come before production is the project's own list, and Errors' settings can change it.
Resolve or ignore an issue on staging, and it no longer holds the gate.

## For a coding agent

```bash
mybeast-errors issues                                    # what is open, the most harmful first
mybeast-errors show <id>                                 # the issue as Markdown, with the stack and the code
mybeast-errors resolve <id> --note "Fixed in abc123"     # when the fix is in
```

An agent that speaks the Model Context Protocol needs no command at all: Errors is an MCP server at
`<MYBEAST_ERRORS_URL>/mcp`, with the same key and the same answers as tools (`list_issues`, `get_issue`,
`release_health`, and with an agent key `resolve_issue`, `reopen_issue`, `snooze_issue`, `add_note`). In Claude Code:

```bash
claude mcp add --transport http mybeast-errors https://services.my-beast.com/errors/mcp --header "Authorization: Bearer $MYBEAST_ERRORS_KEY"
```

## Exit codes

| Code | Means |
|---|---|
| 0 | done (a gate: clean) |
| 1 | a gate: broken; with `--staging`, also what the release made before production and is still open there |
| 2 | its own refusals: a wrong call, no key, a config file others can read, an agent key for a release |
| 3 | the service could not be asked, or refused (a key it does not know, an unknown issue, a change after the subscription ended) |
| 4 | a gate: early or unheard |

It says why in one line. Results go to the standard output, problems to the error output.

## Tests

```bash
/bin/bash tests/run.sh   # against a stand-in of the API (tests/fake-service.php, php -S)
```
