# Wikimum

Next Generation Wikimum!

_This application is under active development and should not be used in production yet_.

## Development

These instructions assume you are using OS X.

Install prerequisites

    brew install postgresql
    gem install overman
    bundle install

Ruby gems are vendored into `vendor/cache`, you should always check in the gems when changing gems. The caching is set up with [`bundle package --all`](https://bundler.io/man/bundle-package.1.html).

### Database setup

Make sure PostgreSQL is running

    postgres

#### Import production database

The dump is made over SSH, as an admin of the VM and with [Starkast/ansible](https://github.com/Starkast/ansible) checked out next to this repo (or in `ANSIBLE_DIR`).

    bin/download_database_backup
    createdb prod-wikimum
    psql postgres://localhost/prod-wikimum < starkast_wiki_backup_2024-06-15_215012.sql

### Start the app

In production, the script `bin/start` is used, but we avoid using that in the `Procfile` because the integration tests reads that command and needs to get the PID of Puma, not the script, in order to cleanly shutdown Puma.

    bin/dev

Go to [http://wikimum.127.0.0.1.nip.io:8080](http://wikimum.127.0.0.1.nip.io:8080) (the GitHub app for development is configured with this address).

### Reviewing page edits

The editor opens with a live **Förhandsvisning** (preview). Select **Diff** to
compare your unsaved title, Markdown content, description, and visibility with
the page when you opened the editor. Added and removed lines have `+` and `−`
markers and line numbers. Switching views preserves your draft; saving and
reopening the editor starts a new comparison. Use the arrow keys to switch
between the focused tabs.

The editor checks every 30 seconds whether someone else saved the page and
warns if so. Saving is rejected if the page changed after the editor was
opened, the form is shown again with the draft kept.

### Bots

A bot is a program allowed to read and replace the content of one page, for
example to keep exchange rates up to date. Create one from **Botar med
skrivrätt** in the editor. It gets a one-time enrollment token, valid for ten
minutes, that it exchanges for its own secret:

    read -rs token
    curl -X POST -H @<(printf 'Authorization: Bearer %s\n' "$token") https://wiki/.api/enroll

Writes must name the version they are based on, taken from the `ETag` of a
read, and are rejected with `412` if the page changed in between:

    read -rs secret
    curl -i -H @<(printf 'Authorization: Bearer %s\n' "$secret") https://wiki/.api/pages/42
    curl -X PUT -H @<(printf 'Authorization: Bearer %s\n' "$secret") -H 'If-Match: "<ETag>"' \
      -H "Content-Type: text/markdown" --data-binary @page.md \
      "https://wiki/.api/pages/42?comment=Updated%20rates"

Edits are attributed to the bot and its owner. The owner and
Starkast members can revoke it. Making a page private revokes grants issued
to non-members, including pending enrollments. Membership is recorded at
creation, so revoke a member's bots manually if they leave Starkast.

[`contrib/wikimum-bot`](contrib/wikimum-bot) wraps this and redoes an edit
when the page changed in between:

    # Paste the enrollment token when running this command, then press Enter.
    eval "$(contrib/wikimum-bot enroll https://wiki)"
    export WIKIMUM_PAGE WIKIMUM_SECRET

    contrib/wikimum-bot -m "Deploy" append "- $(date +%F) api v1.42"
    contrib/wikimum-bot -m "Daily rates" edit ./render-rates

### Environment variables

```bash
# Development and production
DATABASE_URL=postgres://
GITHUB_BASIC_CLIENT_ID=
GITHUB_BASIC_SECRET_ID=
PGGSSENCMODE=disable # https://github.com/ged/ruby-pg/issues/311#issuecomment-1609970533
FETCH_SOCKET=tmp/fetch.sock # where the web workers reach bin/fetch
SESSION_SECRET= # generate with: ruby -rsecurerandom -e 'p SecureRandom.hex(32)'
# Production
SENTRY_DSN=
# Development
REDIRECT_TO_HTTPS=1 # redirect http:// to https://
# Tests
DEBUG=1 # enable debug output from tests that have it
# Set app in maintenance mode
MAINTENANCE_MODE=true
```

### Console

    overman run bundle exec racksh

### Tests

    bundle exec rake

Run single test with [`m`](https://github.com/qrush/m):

    bundle exec m test/integration/app_boot_test.rb:29

### [Migrations][sequel-migrations]

To migrate to the latest version, run:

    bin/dev_db_bootstrap

This Rake task takes an optional argument specifying the target version. To migrate to version 42, run:

    bundle exec rake db:migrate[42]

Manually:

    sequel -E -m migrations -M <n> postgres://localhost/wikimum

## Deployment

### Updating dependencies

The `Gem Bump` workflow in combination with [the `gem-bump` GitHub CLI extension](https://github.com/dentarg/gh-gem-bump) can be used:

```shell
gh extension install dentarg/gh-gem-bump

gh gem-bump sequel 5.99.0
gh gem-bump --merge 860
```

### Production

When CI passes on `main`, the commit is deployed to the OpenBSD VM on Biff (`deploy-biff.yml`), which serves https://starkast.wiki/. The workflow connects to Biff over WireGuard and deploys over SSH, with the keys and settings in the `biff` environment, see [Starkast/ansible](https://github.com/Starkast/ansible). Run `Deploy to Biff` by hand to deploy another commit, e.g. to roll back.

### Sandbox

The app is made of processes that can do as little as possible, so one that's taken over isn't worth much:

| Title in `ps` | What it does | Service |
| --- | --- | --- |
| `puma … [wikimum]` | Starts the web workers again if they exit | `wikimum` |
| `wikimum: web <n>` | Answers requests | `wikimum` |
| `wikimum: fetch` | Fetches link titles for the web workers, with no secrets or database, as a user of its own | `wikimum_fetch` |

On OpenBSD, the web workers and `bin/fetch` confine themselves with [pledge(2)](https://man.openbsd.org/pledge.2) and [unveil(2)](https://man.openbsd.org/unveil.2) before they handle requests, see `Sandbox`. The workers can read the app, its gems and Ruby, write temporary files and reach PostgreSQL and the network, but not see any other files or run programs. `bin/fetch` can't write files either, or load more code. A new feature that needs more has to be allowed there.

It needs cluster mode (`WEB_CONCURRENCY`) and the `pledge` gem, which is only installed with `BUNDLE_WITH=openbsd`. Without the gem, or on other systems, the app runs unconfined.

`bin/fetch` listens on the Unix socket in `FETCH_SOCKET`, `tmp/fetch.sock` by default. Each connection is a line of JSON each way, see `JsonServer`.

#### Debugging

Start with what's running and what it logged. `pU` in `STAT` means pledged and unveiled:

    ps -axwwo pid,user,stat,pledge,command | grep "[r]uby:"
    rcctl ls failed
    grep wikimum_fetch /var/log/daemon | tail

A process logs `class=Sandbox method=confine` with its promises when it's confined. After that, what isn't allowed fails with an error instead of killing the process:

| Error | Means | Fix |
| --- | --- | --- |
| `Errno::ENOSYS`, "Function not implemented" | A promise is missing | `*_PROMISES` |
| `Errno::ENOENT` for a file that exists | The path isn't unveiled | `*_PATHS` |
| `Errno::EACCES` for a file the user can read | It's unveiled with fewer permissions, like `r` | `*_PATHS` |
| `LoadError`, "Can't map ELF object" | `bin/fetch` loads code late | Load it before `confine_fetch` |

To see which system call it was, trace the process while repeating what fails:

    ktrace -i -p <pid>     # ktrace -c stops it
    kdump | grep -B3 -E "errno (2|13|78)|PLDG"

`PLDG` names the missing promise. `NAMI` is the path, and some that don't exist are normal, like in `/etc/ssl/certs`.

To ask `bin/fetch` without the wiki in between, or stand in for it while it's stopped:

    echo '{"url":"https://example.com/"}' | nc -U -w 20 /var/wikimum_fetch/fetch.sock

Link titles failing with "Can't fetch titles right now" means the web workers got no answer from `bin/fetch`, and they log why with `class=LinkTitleClient`. Any other error came from it, and is in its log.

To rule the sandbox out, set `SANDBOX=off` in the service's environment file and restart it. It logs `Not confined`. Remove it again afterwards.

#### Tests

CI's `openbsd` job runs the tests confined, with `bin/ci-openbsd`. It takes Ruby and the Rust gems from pkg.starkast.net, so a new Ruby has to be packaged there first. A gem that isn't is built, which takes a while.

## Code Scanning

GitHub Actions scan the code using [Brakeman](https://github.com/presidentbeef/brakeman).

If you need to ignore a weakness reported, update `config/brakeman.ignore`. You can get the JSON needed by running Brakeman like this:

```bash
docker run -it --rm -v $(pwd):/app -w /app ruby:$(cat .ruby-version) bash
gem install brakeman
brakeman --force --format json .
```

Don't forget to add a `note` attribute to the JSON object when ignoring.

[sequel-migrations]: http://sequel.jeremyevans.net/rdoc/files/doc/migration_rdoc.html

## History

This wiki software was originally developed by [Johan Eckerström](http://github.com/jage) at IMUM HB back in 2005. When we killed the company the software was kept running at [Starkast](http://wiki.starkast.net/) but not much work was done on it. Originally a Rails (1.x) app, it's now a Sinatra based application.

## License

MIT License, see [LICENSE](LICENSE).
