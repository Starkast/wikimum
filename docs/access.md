# Access

Only members of the [Starkast](https://github.com/Starkast) organization on GitHub can log in. That's checked when they do, and a login lasts for 30 days.

## When someone leaves

Remove them from the organization first, or they can log in again. They then lose access within 30 days, but their bots keep working. To end both right away, with the name they had on GitHub when they last logged in:

    bin/revoke-access octocat

If they have changed their name since then, use their GitHub id, which is the `id` in `https://api.github.com/users/<current name>`. That also works when several users have logged in with the same name:

    bin/revoke-access id:583231

Their pages and edits are kept. If they become a member again they get the same user back, but have to create new bots.

Without a name, it lists all active bots, who they belong to and when they were last used:

    bin/revoke-access

## Running it in production

Commands need the service's user and environment:

    sudo -u wikimum sh -c 'cd /home/wikimum/current && set -a && . /home/wikimum/env && . ./release.env && "$@"' sh bin/revoke-access octocat
