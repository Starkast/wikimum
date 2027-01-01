# Wikimum

Next Generation Wikimum!

## Development

These instructions assume you are using macOS.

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

### Access

Anyone can read, except pages marked as private (`concealed`). Everything else requires logging in with GitHub, which only members of the [Starkast](https://github.com/Starkast) organization can. Membership is checked at login, which lasts for 30 days. Logging out ends all of the user's sessions, on other devices too. See [Access](docs/access.md) for what to do when someone leaves.

### Bots

Programs can be allowed to read and replace the content of a page, see [Bots](docs/bots.md).

### Environment variables

```bash
# Development and production
DATABASE_URL=postgres://
GITHUB_BASIC_CLIENT_ID= # for the web workers and bin/api
GITHUB_BASIC_SECRET_ID= # only for bin/api
PGGSSENCMODE=disable # https://github.com/ged/ruby-pg/issues/311#issuecomment-1609970533
FETCH_SOCKET=tmp/fetch.sock # where the web workers reach bin/fetch
API_SOCKET=tmp/api.sock # where the web workers reach bin/api
API_CLIENT_USER= # the web workers' user, when bin/api runs as another
SESSION_SECRET= # generate with: ruby -rsecurerandom -e 'p SecureRandom.hex(32)'
# Production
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

### Dependency updates

[Dependency report](.github/workflows/dependency-report.yml) runs daily at
04:30 Stockholm time. Use `bin/run-dependency-report` to run it on `main` by
hand and follow the run, it needs a logged in [`gh`](https://cli.github.com).

It runs `bundle outdated --parseable` and `arbitre update --freeze` and
lists findings in one **Dependency updates** issue. Gems are listed in a table
that tells if the new version has been out for at least seven days. After the
first report, each run posts one comment listing newly available versions, even
if an action appears in multiple workflows. The issue closes when both checks
are clean and reopens when updates return. A failed scan leaves the
previous report intact.

The report only checks for updates. When updating gems, commit the matching
archives in `vendor/cache` with the lockfile. Keep GitHub Actions pinned to
full commit SHAs with the release tag in a comment.

### Production

When CI passes on `main`, the commit is deployed to the OpenBSD VM on Biff (`deploy-biff.yml`), which serves https://starkast.wiki/. The workflow connects to Biff over WireGuard and deploys over SSH, with the keys and settings in the `biff` environment, see [Starkast/ansible](https://github.com/Starkast/ansible). Run `Deploy to Biff` by hand to deploy another commit, e.g. to roll back. Undo any newer migrations first, with `bundle exec rake 'db:migrate[N]'` in the current release, or the deploy stops. See [Access](docs/access.md#running-it-in-production) for how to run commands there.

### Processes

The app is made of processes that can do as little as possible, so one that's taken over isn't worth much:

| Title in `ps` | What it does | Service |
| --- | --- | --- |
| `puma … [wikimum]` | Starts the web workers again if they exit | `wikimum` |
| `wikimum: web <n>` | Answers requests | `wikimum` |
| `wikimum: fetch` | Fetches link titles for the web workers, with no secrets or database, as a user of its own | `wikimum_fetch` |
| `wikimum: api` | Asks GitHub who is logging in, the only one with GitHub's secret, as a user of its own | `wikimum_api` |

On OpenBSD, the web workers, `bin/fetch` and `bin/api` confine themselves with [pledge(2)](https://man.openbsd.org/pledge.2) and [unveil(2)](https://man.openbsd.org/unveil.2) before they handle requests, see `Sandbox`. The workers can read the app, its gems and Ruby, write temporary files and reach PostgreSQL and the network, but not see any other files or run programs. `bin/fetch` and `bin/api` can't write files either, or load more code. A new feature that needs more has to be allowed there.

It needs cluster mode (`WEB_CONCURRENCY`) and the `pledge` gem, which is only installed with `BUNDLE_WITH=openbsd`. Without the gem, or on other systems, the app runs unconfined.

The web workers reach `bin/fetch` and `bin/api` on the Unix sockets in `FETCH_SOCKET` and `API_SOCKET`. Each connection is a line of JSON each way, see `JsonServer`.

`bin/api` only answers one question, who a login code from GitHub is for. The web workers never see the secret or the access token, and it only listens to their user.

That takes a service with its own user and environment for each, like in production. `bin/start` and `bin/dev` run everything as the same user, with the same environment.

See [Debugging in production](docs/debugging.md) when something doesn't work.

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
