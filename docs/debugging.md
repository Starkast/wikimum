# Debugging in production

The processes are described in the [README](../README.md#processes).

Requests that fail with a 500 are logged with the error, where in the code it was, and the path and user, see `ErrorLog`. The Wikimum dashboard in Grafana groups them, and new kinds are posted to Slack:

    grep class=ErrorLog /var/log/daemon | tail

For anything else, start with what's running and what it logged. `pU` in `STAT` means pledged and unveiled:

    ps -axwwo pid,user,stat,pledge,command | grep "[r]uby:"
    rcctl ls failed
    grep -E "wikimum_(fetch|api)" /var/log/daemon | tail

A process logs `class=Sandbox method=confine` with its promises when it's confined. After that, what isn't allowed fails with an error instead of killing the process:

| Error | Means | Fix |
| --- | --- | --- |
| `Errno::ENOSYS`, "Function not implemented" | A promise is missing | `*_PROMISES` |
| `Errno::ENOENT` for a file that exists | The path isn't unveiled | `*_PATHS` |
| `Errno::EACCES` for a file the user can read | It's unveiled with fewer permissions, like `r` | `*_PATHS` |
| `LoadError`, "Can't map ELF object" | `bin/fetch` or `bin/api` loads code late | Load it before `confine_service` |

To see which system call it was, trace the process while repeating what fails:

    ktrace -i -p <pid>     # ktrace -c stops it
    kdump | grep -B3 -E "errno (2|13|78)|PLDG"

`PLDG` names the missing promise. `NAMI` is the path, and some that don't exist are normal, like in `/etc/ssl/certs`.

To ask `bin/fetch` without the wiki in between, or stand in for it while it's stopped:

    echo '{"url":"https://example.com/"}' | nc -U -w 20 /var/wikimum_fetch/fetch.sock

Link titles failing with "Can't fetch titles right now" means the web workers got no answer from `bin/fetch`, and they log why with `class=LinkTitleClient`. Any other error came from it, and is in its log.

Logins failing means `bin/api` isn't running or GitHub refused, and the wiki logs why with `class=ErrorLog`. This should answer `GitHub refused: bad_verification_code`, anything else is a problem with the credentials or the network:

    echo '{"code":"x"}' | sudo -u wikimum nc -U -w 45 /var/wikimum_api/api.sock

`bin/api` leaves GitHub's responses out of its log, as they can have the access token.

To rule the sandbox out, set `SANDBOX=off` in the service's environment file and restart it. It logs `Not confined`. Remove it again afterwards.
