# Bots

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

[`contrib/wikimum-bot`](../contrib/wikimum-bot) wraps this and redoes an edit
when the page changed in between:

    # Paste the enrollment token when running this command, then press Enter.
    eval "$(contrib/wikimum-bot enroll https://wiki)"
    export WIKIMUM_PAGE WIKIMUM_SECRET

    contrib/wikimum-bot -m "Deploy" append "- $(date +%F) api v1.42"
    contrib/wikimum-bot -m "Daily rates" edit ./render-rates
