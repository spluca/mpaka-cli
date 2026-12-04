# mPaka CLI

## Install the CLI

The supported release channel is published from `https://cli.mpaka.dev`.
It does not require Rust or administrator privileges.

On Linux and macOS:

```bash
curl -fsSL https://cli.mpaka.dev/install | bash
mpaka --version
```

To install an exact immutable release, pass its version to the installer:

```bash
curl -fsSL https://cli.mpaka.dev/install | bash -s -- --version v0.3.0
```

Pinned installs work for v0.3.0 and later. Earlier releases are signed by the
retired release key, which current installers reject.

On Windows PowerShell:

```powershell
irm https://cli.mpaka.dev/install.ps1 | iex
mpaka --version
```

The installers download only over HTTPS, verify the signed release manifest
and the SHA-256 hash of the selected archive, reject unexpected archive
entries, and install to a user-owned directory. Unix installs use
`~/.local/bin`; Windows installs use `%LOCALAPPDATA%\mPaka\bin`.

The `curl | bash` form necessarily trusts the installer script delivered over
HTTPS. The embedded public key protects release metadata and binary archives,
not the initial script itself. For a higher-assurance installation, download
`install` or `install.ps1`, inspect it, and run it locally. The embedded key is
also available in the source tree for independent verification.

Supported release targets:

| Platform | Architecture | Target |
| --- | --- | --- |
| Linux | x86_64 | `x86_64-unknown-linux-musl` |
| Linux | ARMv7 | `armv7-unknown-linux-musleabihf` |
| Linux | AArch64 | `aarch64-unknown-linux-musl` |
| Windows | x86_64 | `x86_64-pc-windows-msvc` |
| macOS | x86_64 | `x86_64-apple-darwin` |
| macOS | Apple Silicon | `aarch64-apple-darwin` |

The release channel keeps versioned artifacts immutable. Current clients and
installers use `latest-v2`, which is updated only after all versioned objects
have been uploaded and publicly verified. The original `latest` pointer stays
on the signed v0.2.0 compatibility release so an older v0.1.0 installation can
still cross the signing-key rotation safely.

The CLI can check and apply updates after installation:

```bash
mpaka self-update --check
mpaka self-update
mpaka self-update --version v0.3.0  # explicit rollback or pin (v0.3.0 or later)
```

If you still have v0.1.0 after the signing-key rotation, run `mpaka self-update` twice: the first run installs the trusted v0.2.0 bridge and the second moves from
that bridge to the current `latest-v2` release. Do not try to jump directly
from v0.1.0 to a later explicit version; the old client correctly rejects the
new signing key.

On Linux and macOS, `mpaka self-update` in v0.2.0 and earlier replaces the
binary without its executable permission, so the updated `mpaka` fails with
`permission denied`. Restore the permission after each of those updates,
including between the two v0.1.0 steps above:

```bash
mpaka self-update                 # v0.1.0 -> v0.2.0
chmod +x ~/.local/bin/mpaka
mpaka self-update                 # v0.2.0 -> current release
chmod +x ~/.local/bin/mpaka
```

Alternatively, rerun the installer, which always installs an executable
binary. Updates that start from v0.3.0 or later keep the permission.

If a current release must be withdrawn, the operator moves `latest-v2` back to
an already published known-good version of v0.3.0 or later. Earlier releases
are signed by the retired key, so current clients reject them. Existing
immutable versions remain available for pinned installs and rollback.

On Windows, self-update uses a short-lived helper process to replace the
executable after the running process exits. An interrupted update leaves the
existing executable in place.

The workspace includes a Rust CLI named `mpaka`. Account commands use the web
session boundary; execution commands use an execution API key. The web console
does not accept source code for execution.

## Configuration

The CLI uses the mPaka API at `https://api.mpaka.dev` by default. Set
`MPAKA_API_URL` or pass `--endpoint` to use another API endpoint.

The opaque web session is stored under `~/.config/mpaka/sessions/` using a
SHA-256 identifier derived from the API endpoint. This prevents a session
issued by one server from being sent to another when `--endpoint` changes. Set
`RUSTBOX_SESSION_FILE` to use an explicit path instead. The file is created with
owner-only permissions on Unix; symlinked or insecure session files are
rejected, and Unix reads use a no-follow file descriptor to avoid following a
symlink introduced concurrently.

## Commands

```bash
mpaka register --email user@example.com
mpaka login --email user@example.com
mpaka whoami
mpaka logout
mpaka api-keys create --name development
mpaka api-keys list
mpaka api-keys rotate <KEY_ID>
mpaka api-keys delete <KEY_ID>
export MPAKA_API_KEY='...'
mpaka run --file script.py
mpaka run --file script.py --idempotency-key deploy-check-1
mpaka run --file script.py --async --json
mpaka run --file script.py --max-poll-attempts 1200
mpaka run --file script.py --cpu-profile high_cpu --memory-profile high_memory
mpaka run --file script.py --vcpu-count 2 --memory-mb 512
cat script.py | mpaka run --stdin
mpaka environments create --requirements requirements.txt
mpaka environments list
mpaka environments list --page 2 --page-size 50
mpaka environments get <ENVIRONMENT_ID>
mpaka environments wait <ENVIRONMENT_ID> --wait-timeout-ms 60000
mpaka run --file script.py --environment <ENVIRONMENT_ID>
mpaka environments create --language node --package-json package.json --package-lock package-lock.json --json
mpaka environments wait <ENVIRONMENT_ID> --wait-timeout-ms 60000
mpaka run --language javascript --file script.mjs --environment <ENVIRONMENT_ID>
mpaka run --language typescript --file script.mts --environment <ENVIRONMENT_ID>
mpaka executions list
mpaka executions list --page 2 --page-size 50 --status completed
mpaka executions get <EXECUTION_ID>
mpaka executions cancel <EXECUTION_ID>
mpaka executions wait <EXECUTION_ID> --wait-timeout-ms 60000
mpaka limits
mpaka limits --json
mpaka usage --period 30d --group-by day
mpaka quota
```

Passwords are read from the terminal without echoing on Unix and Windows.
Automation can use `--password-stdin`; passwords are never accepted as
command-line arguments:

```bash
printf '%s\n' "$MPAKA_PASSWORD" | mpaka login \
  --email user@example.com --password-stdin
```

`whoami --json` writes the identity response to stdout. `whoami` uses the stored
session to call `GET /v1/me`. `logout` calls
`POST /v1/logout` and removes the local session after the server accepts the
logout, including an already-expired session.

`api-keys` uses the stored web session. Creating, rotating, and deleting keys
requires an owner account. Create and rotate return the secret once; the CLI
prints the returned secret once to stdout (including with `--json`) and warns
on stderr. The CLI does not persist it. Treat this output as sensitive: avoid
shell tracing, CI log capture, and build artifacts when creating or rotating a
key. Store it in a system secret manager or export it as `MPAKA_API_KEY` for
execution commands. `list` returns metadata only, while `delete` revokes a key.

`run` requires `MPAKA_API_KEY` and submits Python through
`POST /v1/executions`, then polls `GET /v1/executions/{id}` until the execution
is terminal. By default it makes up to 240 polling attempts at 250 ms
intervals, counting the response returned by the initial submission as the
first attempt. Use `--max-poll-attempts <N>` to choose another positive
bounded polling budget. If that budget is exhausted, the command returns a
non-zero status and reports the execution ID and last known lifecycle status
so the same execution can be inspected with
`mpaka executions get <EXECUTION_ID>`.

The CLI generates an `Idempotency-Key` when `--idempotency-key` is omitted and
prints that generated key to `stderr` before submission. If submission is
ambiguous because the connection fails, rerun the same request with that key
to recover the original submission instead of creating a duplicate. The key
is not an API credential. Create the execution
API key in the API keys section of the web console and keep it in the
environment or a server-side secret store; do not pass the API key as a
command-line argument. Optional execution limits are `--timeout-ms` (default
`3000`), `--memory-mb` (default `128`), `--cpu-profile`, `--memory-profile`,
`--vcpu-count`, and `--environment`. A CPU profile conflicts with a numeric
vCPU count; a memory profile conflicts with `--memory-mb`. Use `mpaka limits`
to discover current bounds and profiles. Use either `--file <PATH>` or
`--stdin`; source reads stop after 16 KiB plus one byte.

`--async` returns the accepted execution immediately. It does not poll or
cancel the remote job. Use `mpaka executions wait <ID> --wait-timeout-ms 60000`
to wait later. When that local deadline expires, the command reports the last
known state and leaves the remote execution running.

`environments create` accepts a text file with up to 32 pinned requirements.
Environment creation is asynchronous; use `environments wait` and then pass
the ready environment ID to `run --environment`. `environments list` accepts
`--page` and `--page-size` (defaults `1` and `25`) and passes them to the API as
`page` and `page_size`. `environments wait` prints the final response, including
with `--json`; `ready` exits successfully, while `failed` exits non-zero. Its
`--wait-timeout-ms` deadline covers each HTTP request as well as the polling
interval, and a timeout prints the last response received before exiting
non-zero.

For a controlled Python environment acceptance, configure `MPAKA_API_URL` and
`MPAKA_API_KEY` through the operator's secret store, then run the CLI before
the MCP client against the same frozen API candidate. Create
`requests==2.32.3`, wait for `ready`, and run the import twice with distinct
idempotency keys using the returned environment ID. Save `--json` responses
for the environment and executions so the campaign can correlate their IDs,
statuses, output, execution mode, and artifact digest. Require stdout
`2.32.3`, exit code `0`, and Firecracker execution mode. The public API does
not expose the Executor cache state; correlate the second execution ID with
Executor logs to verify a local artifact cache hit. A CLI timeout, API error, failed
environment, non-Firecracker result, or `mock_no_code_execution` response
fails acceptance; preserve the response and error code for diagnosis.

The shared controlled deployment procedure is
[`python-environment-campaign.md`](https://github.com/antpard/rustbox/blob/main/docs/operations/python-environment-campaign.md).
It checks `/openapi.json` against this client's contract fixture before
running CLI and then MCP with the same environment ID. The fixture in
`contracts/openapi.json` is synchronized from the RustBox snapshot; use the
RustBox contract-check command before accepting a client or API change.

The command prints status, mode, exit code, stdout, and stderr. A zero process
exit code means the API reports `completed`, the result is not
`mock_no_code_execution`, and the program returned exit code `0`. A non-zero
program exit code, a missing exit code, `failed`, `timed_out`, or `cancelled`
status all produce a non-zero CLI exit code. Local control-plane runs may
report `mock_no_code_execution`; that is an explicit not-executed result and
not evidence of production Python sandbox execution.

Execution inspection commands use the same API key:

```bash
mpaka executions list
mpaka executions list --json
mpaka executions get "$EXECUTION_ID"
mpaka executions get "$EXECUTION_ID" --json
mpaka executions cancel "$EXECUTION_ID"
```

`list` supports server pagination and `--status`, `--language`, `--query`, and
`--created-on` filters. `get` returns lifecycle metadata plus stdout, stderr,
exit code, and mode. `cancel` requests cancellation and prints the state
returned by the API; completion can win a race with cancellation, so the
returned terminal status is authoritative. Use `--json` when another program
will consume the result.

Missing credentials, transport failures, invalid IDs, and API error responses
return a non-zero exit code. Inspection commands return zero when the API
request succeeds, even when the execution itself is `failed`, `timed_out`, or
`cancelled`.

`limits`, `quota`, and `usage` read current API configuration and tenant-scoped
metering data. `usage` uses `GET /v1/usage/summary`; `--period` accepts `1d`
through `366d`, and `--group-by` currently accepts only `day`. These commands
accept `--json` for machine-readable output.

The CLI does not print session tokens or passwords. API-key creation and
rotation are the exceptions: they print the one-time secret as described above.
The same API-key execution contract is intended for the future TypeScript and
Python SDKs.
