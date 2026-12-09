# Plan: behaviour fixes from the rule audit

## Status

- State:   done
- Tier:    high
- Tier-grammar: 5
- Updated: 2026-12-09
- Next:    none — merged as PR #23, released as `v0.2.2`
- Finalized: 2026-12-03 — eight signed commits, release gate `task clean check` green, pushed; merged 2026-12-06 as `c4e4d15`
- Reviewed: 580a200
- Executed: W0 `8245393`; PA, PR with PC, PS, PD, PW merged; two fix passes; integration gate
  `task clean check` exit 0 at `580a200` (run under `LC_ALL=C`): 585 tests in five runs passed, 3 skipped
  (one keychain test, two that need root)
- Review: PA on its own (security, one fix pass); the branch with six seats (no cross-model pass: no second
  harness on `PATH`), Needs Work with 1 Block (ADR 0009 named the removed `main.swift`), fixed; delta round
  over the first fix pass closed all eleven items and raised 1 Warn, fixed in the second fix pass. The second
  fix pass (`580a200`) is covered by the gate, not by a review seat.
- Gate history: red at `b43ed77` (`scripts/lint-boundaries.sh` named `main.swift`), red at `7c9391d`
  (`VsockAcceptorTests` read a pipe before the last holder closed it), green at `0845e9c` and `580a200`
- H1: `RESULT pass ~/.parbake-e2e/receipts/20261202T170526Z-21f7e14d.json`, run-id
  `20261202T170526Z-21f7e14d`, published path at `e833a36`, exit 0, cleanup complete. Two runs before it:
  `20261130T183507Z-3c0f6f4d` refused by P09 (a stock container existed; removed on the human's word), and
  `20261202T170026Z-83bb0d7f` failed in E12 after 216 s during the restore image download, cause not shown.
- Host defect, on `main` too and not fixed here: `filter_msg` keeps the first six lines and 400 bytes of a
  failed command's output. In E12 the download progress fills them, so the receipt and the message lose the
  last line, which names the failure.
- H2 passed on 2026-12-03 at `964030e`, in a guest from a bundle that this branch's `parbake create` built
  (agent `1 0.0.0-dev`, running as root):
  - S-008: after the stop, `dev-env.sh status` prints `no container services run`, exit 0.
  - S-009: a first `up` ended by SIGTERM right after the stop of the installed services (exit 143) leaves
    the state file; a second `up` starts the development services; `down` starts the installed ones and
    removes the file.
  - S-005, success path: `container ls` shows the guest running with an address.
  - S-003: during `container exec --env TOKEN=s3cret --user runner … sleep 30`, root's `ps -axww -o user,args`
    holds no `s3cret`, `/var/run/parbake-agent/env` (mode 1733) is empty, and the job prints
    `user=runner TOKEN=s3cret`, the login keychain and `Aqua`.
  - S-001: `parbake-agent -5` prints the port error and the usage line, exit 64, no crash report.
  - S-002: a second agent on port 1024 prints `cannot start: listen on vsock port 1024 failed: Address
    already in use`, exit 69; the next `container exec` still answers.
- H2 deviations: step 2 built a new bundle instead of `parbake agent install` into a clone, because the
  keychain password did not match the account of the installed bundle; `agent install` with this branch's
  agent is therefore not shown on the host. The `up` was ended through a wrapper around the installed CLI,
  with SIGTERM, since bash ignores a sent SIGINT while a child that exits normally runs. S-005's failure
  path (a vmnet start that never answers) is covered by tests only.
- Branches: `hex/audit-behaviour-fixes` from `main` `ae8d155`, created by the human; pipelines ran in
  detached worktrees under `.agents/worktrees/` and merged by SHA.
- Open questions: the three recommendations are accepted (run started 2026-11-27).
---

## Overview

**Author:** Christian Semmelmann, with an automated planning assistant
**Date:** 2026-11-26
**Scope:** small (1–3 days) · **Reversibility:** two-way door
**Related ADRs:** [0003](../../docs/adr/adr_0003_controlled_shutdown_over_ssh.md) ·
[0006](../../docs/adr/adr_0006_guest_agent_speaks_the_sandbox_context_protocol.md) ·
[0008](../../docs/adr/adr_0008_what_a_ci_executor_can_rely_on.md) ·
[0014](../../docs/adr/adr_0014_one_runner_and_one_error_type_per_module.md)
**Related spec:** [spec_guest_agent.md](../../docs/specs/spec_guest_agent.md)
**Input:** the audit of the tree at `757b562` against the `swift-quality` and `shell-quality` rules
(2026-11-26). Every site below was confirmed by reading at `4a06f1e`; none was confirmed by a run.

The contract IDs `C-001`… and scenario IDs `S-001`… are this plan's own join keys. They are not
the IDs of `spec_guest_agent.md`, and they never appear in code, comments or test names.

## Objective

Remove the behaviour defects the audit found: an agent that traps on a bad port, job environment
values readable in the guest's process list, a blocking wait on the bootstrap route, waits that
ignore cancellation, unbounded output capture, and host scripts and workflow steps that can report
the wrong result or lose the fact that installed services must be restored.

## Scope

### In scope

- `parbake-agent`: entry point and arguments, the two re-exec modes, the root launch path,
  `GuestProcess.wait`, `AgentCommand`.
- `RuntimeMacOS`: the DHCP interface start, the vsock acceptor, `HostProcess` capture.
- `parbake`: the `agent-probe` output read.
- `scripts/package-e2e.sh`: every match on captured output.
- `scripts/dev-env.sh`: `running_apiserver`, `status`, the restore fact in `up`, the pin values given to git.
- `.github/workflows/release.yml`, `announce.yml`: the shell of `run:` steps, the digest step.

### Out of scope

- Gates: warnings as errors, `swift format lint --strict`, `.swift-version`, `swiftSettings`,
  `.shellcheckrc`, `.editorconfig`, a docs gate.
- The mechanical docs and comment cleanup, `try?` markers, `@unchecked Sendable` comments.
- A `Secret` type for guest passwords; `NSLock` to `Mutex`.
- The eight Virtualization.framework continuations in `MacOSVirtualMachine.swift`
  (`start`, `start(options:)`, `install`, `connect`, `saveState`, `restoreState`, `requestStop`,
  `forceStop`). The framework offers no way to cancel these operations, and each callback fires
  once. `RuntimeService` checks its state across `await virtualMachine.start()` and `forceStop()`
  (`RuntimeService.swift:233-246`, `:357-378`); a cancellable await would return while the
  operation still runs and break those checks.
- `try? message.networkBootstrapInfos()` in `RuntimeEnvironment+Live.swift`: a decode failure falls
  back to NAT without a log line. Whether to fail the bootstrap or to log is a product decision
  (see Deferred findings).
- Anything an accepted ADR decides otherwise: macOS only (0005, 0007), surviving grandchildren and
  the exit codes of `parbake` (0014).

## Technical Approach

### Key decisions

| # | Decision | Chosen | Alternative, and why not |
|---|---|---|---|
| D1 | How the job environment reaches a process the root agent starts as another account | The agent writes the environment to a file only that account can read, and starts itself as `parbake-agent --exec-environment FILE -- EXECUTABLE ARGS…` behind `launchctl asuser` and `sudo -u`. That mode reads the file, removes it, and replaces itself with the executable. No value is on any argument vector. | `sudo --preserve-env=LIST`: sudo's own filtering decides which variables survive, and the policy may refuse. Dropping privileges in the agent itself, without sudo: depends on `launchctl asuser` passing the environment, unverified, and replaces sudo's account switch with hand-written `setuid` code. Both need a guest run to even try; the file mode is unit-testable. It reuses the `--controlling-terminal` re-exec pattern (`Terminal.swift:48`). |
| D2 | What a capture limit does when the child writes more | The runner keeps reading to the end and drops the bytes past the limit, so the child never blocks (ADR 0014, deadlock hazard). Status and timing stay what they are. The result says the output was cut; a caller that reads the output treats a cut result as a failure, a caller that reads only the status is unaffected. | Stopping the child at the limit: changes exit status and timing, and a caller could no longer tell a cut from a crash. |
| D3 | Cancellable waits | One internal type in `RuntimeMacOS`, `CallbackWait<Value>`, holds a one-shot result, a structured timeout and a cancellation handler. The DHCP start and the vsock acceptor use it. `ExitLatch` stays as it is. | A cancellation handler written by hand at each site: three copies of the lock-and-resume-once logic. |
| D4 | Matches on captured output in `package-e2e.sh` | A match reads the capture from a here-string, never from a pipe, so no writer can get SIGPIPE under `pipefail`. | Dropping `pipefail` around each match: hides real failures of the left side elsewhere. |
| D5 | The restore fact in `dev-env.sh up` | `up` never deletes the state file. It writes it, when absent, after the confirmation prompt and before it stops the installed services. `down` starts the installed services whenever the file exists, and removes it. | A trap that writes the file on a signal: does not cover SIGKILL. A stale file makes `down` start installed services once more than needed (see Deferred findings). |
| D6 | The shell of workflow `run:` steps | `defaults.run.shell: bash` at workflow level in `release.yml` and `announce.yml`; GitHub then runs `bash --noprofile --norc -eo pipefail {0}`. The digest step assigns each digest to a variable before it writes the output, because `echo "…$(a \| b)"` returns the status of `echo`. | `set -o pipefail` in each step: one line per step, and a new step forgets it. |
| D7 | Error type of the agent's argument parser | A new case `AgentError.usage(String)`; ADR 0014 keeps `AgentError` the one error type of `parbake-agent`. | A second type `AgentUsageError`: deviates from ADR 0014 for no gain. |

### Constitution deviations

None. No constitution is named in project context.

## Component Contracts

### `parbake-agent` entry point

**C-001 Arguments.** `AgentArguments.parse(_ arguments: [String]) throws(AgentError) -> AgentArguments`
with `port: UInt32`.

- No argument gives port 1024.
- One argument made only of the ASCII digits `0`–`9`, with a value from 1 to 4294967294, gives
  that port; leading zeros are accepted (`007` is 7).
- Anything else throws `AgentError.usage`: a sign (`+5`, `-5`), a non-number (`abc`), `0`, a value
  above 4294967294 (4294967295 means any port to vsock), an empty string, or a second argument. The text names the argument and the
  accepted range.

**C-002 Entry point, order and exit codes.** The agent has no top-level code: a `@main` type owns
`main()`, in a file that is not `main.swift`.

Order of `main()`:
1. The two re-exec modes (`--controlling-terminal`, `--exec-environment`) run first, before the
   agent changes any signal disposition, so an ignored SIGPIPE never reaches a job.
2. `signal(SIGPIPE, SIG_IGN)`, then `AgentArguments.parse`.
3. The vsock listener is bound. Only when that succeeded is the Unix socket path unlinked and
   bound, under umask 077; a second agent on the same port therefore never removes the socket of
   the running one.
4. The agent waits for the gRPC server's listening address, sets umask 022, and logs the startup line.

| Situation | Standard error | Exit |
|---|---|---|
| `AgentError.usage` | `parbake-agent: <text>` and one usage line | 64 |
| The vsock listener cannot be bound, or the gRPC server fails before it reports a listening address | `parbake-agent: <what>: <error>` | 69 |
| The gRPC server ends with an error after it listened | `parbake-agent: <error>` | 70 |

`AgentExit.code(for: any Error, listening: Bool) -> Int32` maps the table and is a pure function.
No path ends in a Swift runtime trap or in "Error raised at top level".

### `parbake-agent` root launch path

**C-003 Environment file.**
`EnvironmentFile.write(_ environment: [String], owner: uid_t, group: gid_t, base: String, components: [String]) throws(AgentError) -> String`
(live defaults: base `/var/run`, components `parbake-agent`, `env`)

- Walks the components below `base` through directory descriptors (`openat` with `O_NOFOLLOW`,
  `mkdirat` when missing). A component that is a symbolic link, not a directory, or not owned by
  the effective uid is refused with `AgentError.failedPrecondition`, and nothing below it is touched.
  The last directory gets mode 1733 by `fchmod` (sticky; anyone may create and search, nobody but
  root may list); a parent it creates gets 0755.
- An environment or a file larger than 1 MiB is refused, on write before anything is created.
- Creates `<directory>/<uuid>` with `open(O_CREAT | O_EXCL | O_NOFOLLOW | O_WRONLY, 0600)`, writes
  the entries each ended by one NUL byte, then `fchown(fd, owner, group)` and `fchmod(fd, 0400)` on
  the open descriptor; never `chown(path)`.
- Refuses an entry that contains a NUL byte, or whose key (the text before the first `=`) is empty,
  with `AgentError.invalidArgument`. The file is removed when any step after the create fails.
- `EnvironmentFile.read(_ path: String) throws(AgentError) -> [String]` opens with `O_NOFOLLOW`,
  requires a regular file owned by the effective uid, and returns the entries in order. Content
  that does not end with a NUL byte (other than an empty file) is refused.
- `EnvironmentFile.sweep(base:components:)` removes every regular file in the verified directory; the agent calls it once
  at startup, as root only, after the vsock listener is bound.
- The file is removed, not overwritten; the guest's disk is discarded with the container.

**C-004 `--exec-environment` mode.** `parbake-agent --exec-environment FILE -- EXECUTABLE ARGS…`
reads FILE with `EnvironmentFile.read`, unlinks it (the sticky directory lets the owner remove its
own file), and replaces itself with EXECUTABLE, with exactly the entries of FILE as its environment
and `[EXECUTABLE] + ARGS` as its arguments.

- A missing `--`, a missing EXECUTABLE, a FILE that fails `read`, a failed unlink, or a failed
  `execve` prints `parbake-agent: <what>: <system error>` and exits 127, as `--controlling-terminal` does.
- The file is unlinked before `execve`; when the unlink fails, nothing is executed.
- The mode changes no signal disposition and sets no variable of its own.

**C-005 Launch.** `Launch.init(process:dependencies:)` takes
`Launch.Dependencies { currentUID: () -> uid_t; requireGUISession: (uid_t, String) async throws -> Void; temporaryDirectory: (Account) async -> String?; writeEnvironmentFile: ([String], Account) throws(AgentError) -> String; agentPath: () -> String? }`
with a live default, so the root path is testable without root.

- For an account other than the agent's own, when `currentUID()` is 0, `Launch.arguments` is
  `/bin/launchctl asuser <uid> /usr/bin/sudo -u <name> -- <agent> --exec-environment <file> -- <resolved> <args…>`,
  and `Launch.environmentFile` is `<file>`. The environment given to `posix_spawn` for
  `launchctl` is `PATH=/usr/bin:/bin:/usr/sbin:/sbin` alone.
- For every entry `K=V` of the launch environment with a non-empty `V`, no argument equals or contains `K=V`.
- A missing agent path throws `AgentError.failedPrecondition`. The same-account path is unchanged.
- `GuestProcess` removes `Launch.environmentFile`, if it still exists, when `posix_spawn` fails,
  when `start()` throws after the file was written, and when the process has ended.
- The client of the agent is the host plugin; keys are not checked beyond C-003.
- `Account` gains `gid`, read from the same password entry as the uid; the live
  `writeEnvironmentFile` passes it to `EnvironmentFile.write`.

### `parbake-agent` waits and capture

**C-006 `GuestProcess.wait` and cancellation.** `func wait() async throws(CancellationError) -> Exit`.
When the calling task is cancelled before the process ends, `wait()` throws within one second, the
process keeps running, and `waiterCount` (internal, for tests) is back to its value before the
call. A later `wait()` from another task still returns the exit. `SandboxService`'s wait route
answers a cancelled wait with `RPCError(code: .cancelled, …)`.

**C-007 `AgentCommand.capture` limit.**
`capture(_:_:) async -> (status: Int32, output: String, truncated: Bool)?`. Standard output past
`AgentCommand.outputLimit` (1 MiB) is read and dropped, the status is the program's own, and
`truncated` is true. Output of exactly the limit is not truncated. Nil still means the program
could not be started. `GUISession` reads only the status, so a long `launchctl print` still counts
as a session. `TemporaryDirectories` treats a truncated `getconf` result as no directory.

### `RuntimeMacOS`

**C-008 `CallbackWait<Value: Sendable>`** (internal, `Sources/RuntimeMacOS/CallbackWait.swift`).

- `finish(_ result: Result<Value, any Error>) -> Bool`: the first call wins and returns true; later
  calls do nothing and return false.
- `wait(timeout: Duration?, onTimeout: @Sendable () -> any Error) async throws -> Value`:
  returns the result of `finish`, also when `finish` ran before `wait`.
  With a timeout and no `finish` in time, it throws `onTimeout()`.
  When the calling task is cancelled first, it throws `CancellationError` within one second.
  After a timeout or a cancellation, a later `finish` returns false.
- After `wait` returns or throws, no task it started is still running and the type holds no continuation.
- One waiter at a time; a second concurrent `wait` is a programmer error and fails a debug assertion.

**C-009 DHCP start.** `GuestDHCPServer.start(on:) async throws`, with the three vmnet calls behind
`GuestDHCPServer.Interface { start; setEventCallback; stop }` (internal, live default).

- It never blocks a thread: no `DispatchSemaphore`, and no `queue.sync` on the start path or on its failure paths.
- Without an answer from vmnet within 10 seconds it throws the failure `startFailure` builds today.
- The interface reference that the start call returned is stopped, on the server's queue and
  without blocking the caller, on every failure after that point: timeout, cancellation of the
  calling task, a failure status, a missing MAC address, a refused event callback. A callback that
  arrives after the timeout or the cancellation stores nothing; the reference is already stopped.
- On success the interface, MAC address and packet size are stored on the server's queue before the event callback is set.
- `LiveNetwork.startDHCPServer` and `allocate` await it; the error texts and codes a caller sees are unchanged.

**C-010 Vsock acceptor.** `VsockPortListener.accept(timeout:)` keeps its results (the connection, or
`RuntimeFailure.timeout("the guest did not connect to vsock port N")`). In addition: a connection
that arrives first ends the timer at once, and a cancelled caller gets `CancellationError` within
one second. A connection that arrived before `accept` was called is still returned. `VsockAcceptor`
and its `finish` become internal so tests reach them.

**C-011 `HostProcess` capture limit.** `HostProcess.run` gains
`captureLimit: Int = HostProcess.defaultCaptureLimit` (8 MiB); `Stream.capture` stays as it is.
`ProcessOutput` gains `outputTruncated` and `errorOutputTruncated`, both false by default.

- Up to and including the limit, behaviour is unchanged.
- Past the limit the runner reads to the end, keeps the first `captureLimit` bytes of that stream
  and sets its flag. Status and `timedOut` are what they would be without a limit.
- `GuestShell.run` returns `Result(status: -1, output: "", errorOutput: "ssh wrote more than <limit> bytes of output")`
  for a cut stream; the `failed` constant stays for the other failures.
- `GuestCredentials` throws `RuntimeFailure.internalError("security wrote more than <limit> bytes of output")`.
- The `security` text is a row of the golden table in `RuntimeFailureGoldenTests`, built by production
  code. The `ssh` text is a `GuestShell.Result`, not a `RuntimeFailure`; `GuestShellTests` pins it.
- A read of a captured stream that fails marks the stream as cut; a cancelled or timed-out run does not.

### `parbake`

**C-012 `agent-probe` read.** The probe reads at most 8 MiB from each stream of the guest process,
keeps reading and dropping past it, and prints `agent-probe: <stream> was cut at 8388608 bytes`
for a cut stream. The line is diagnosis only; the probe's checks on installer output go through `GuestShell`.

### `scripts/package-e2e.sh`

**C-013 Capture matches.** A helper `cap_match GREP_OPTIONS… PATTERN` matches against `CAP_OUT`, a
newline, `CAP_ERR`, read from a here-string.

- The six sites that pipe `printf` of a capture into `grep -q` use it: `cap_class`,
  `e04_verify_negative`, `install_pkg`, `e12_create_bundle`, `e13_run_guest`, `e16_stop_remove`.
- `e15_exec_guest` and `doc_has_exit_codes` no longer pipe into `head` or an early-exit reader;
  `ref_digest`'s `awk` reads all of its input.
- `filter_msg` is unchanged: its pipeline's status is discarded and `head` has taken its lines
  before the writer can fail.
- The temporary file bash 3.2 creates for a here-string stays where the shell puts it: `/bin/bash`
  on macOS writes it to `/private/var/tmp` whatever `TMPDIR` holds, with mode 0600, and removes it
  at once. The script does not change `TMPDIR`.
- With a capture of 1 MiB that holds the pattern on its first line, every function above gives the
  same answer as with a 100-byte capture.

### `scripts/dev-env.sh`

**C-014 `running_apiserver` and `status`.** `running_apiserver` prints the program path when the
service is loaded and nothing otherwise, and returns 0 in both cases, whatever `launchctl print`
exits with and however long its output is. `status` prints exactly one of its three lines and exits 0.

**C-015 Restore fact.** `up` never deletes the state file. When installed services run, it writes
the file, if absent, after the confirmation prompt was answered with yes (or `-y`) and before
`system stop`. An aborted prompt writes nothing. When the stop fails or the script is killed after
the write, the file exists; `down` starts the installed services and removes it. A second `up`
after an interrupted one keeps the file.

**C-016 Pin values.** `sync_source` refuses, before any `git` call, a `location` that is not
`https://github.com/extra-code/container` with optional `.git`, and a `revision` that is not
exactly 40 lowercase hexadecimal characters. The message names the field and `Package.resolved`;
the exit status is 1. `git clone` gets `--` before the location. A clone whose `origin` is another
repository is refused before `fetch` or `checkout`; the message does not print the URL. A `CONTAINER_SRC` override is
used as it is, as today.

**C-017 Self-test.** `scripts/dev-env.sh --self-test` is dispatched before any other command.

- Before any case it creates a temporary directory and reassigns `PLUGIN_ROOT`, `MANAGED_SRC`,
  `CONTAINER_SRC`, `DEV_APP_ROOT`, `DEV_LOG_ROOT`, `INSTALLED`, `DEV` and `STATE_FILE` to paths
  inside it, whatever the environment holds, and puts the stub directory first on `PATH`.
- It refuses to run a case, exit 1, unless the stubs `launchctl`, `git` and `container` exist and
  are executable and every reassigned path lies inside the temporary directory.
- It covers C-014 (stub `launchctl` exiting 113; one printing 100 KiB with the `program =` line
  first), C-015 (stub `container` whose `system stop` fails; an aborted prompt; a second `up`) and
  C-016 (one `Package.resolved` fixture per refused value, asserting the stub `git` was never called).
- It prints one line per case and exits 0 only when all pass. `task lint` runs it (`lint:dev-env`).

### Workflows

**C-018 Step shell and digests.** `release.yml` and `announce.yml` set `defaults.run.shell: bash`.
In the digest step each digest is assigned to a variable (`digest="$(shasum … | cut …)"`) and then
written to `GITHUB_OUTPUT`, so a failing `shasum` fails the step there and in the verify step.

## User-Experience Scenarios

**S-001 A wrong port.** `parbake-agent -5` prints the usage error and exits 64. No crash report is written.

**S-002 A port already in use.** A second agent on the same port prints the bind error and exits
69; the first agent keeps answering.

**S-003 A job with a secret in its environment.** `container exec --env TOKEN=s3cret --user runner
<id> sleep 30`, with the agent running as root: `ps -axww -o args` in the guest shows no `s3cret`
in any process. The job sees `TOKEN=s3cret`, the login keychain and its Aqua session as before.
`/var/run/parbake-agent/env` is empty while the job runs.

**S-004 A cancelled wait.** A client that drops a `container exec` wait leaves no waiter in the agent.

**S-005 A network that never answers.** A vmnet start without a callback fails the bootstrap after
10 seconds with today's error, and the interface is stopped. Other routes of the plugin answer meanwhile.

**S-006 A guest command that floods output.** A command over SSH that writes 20 MiB fails with the
"wrote more than" text instead of growing the plugin's memory.

**S-007 A long capture in the package run.** `parbake create` printing more than a pipe buffer of
progress still passes E12; an install that prints the "without signature verification" line after
64 KiB of output is still recorded as unverified.

**S-008 `dev-env.sh status` with nothing running** prints `no container services run` and exits 0.

**S-009 `dev-env.sh up` interrupted** between the stop and the start of the development services:
a second `up`, then `down`, starts the installed services again.

**S-010 A tampered pin.** A `Package.resolved` whose container `revision` is `--upload-pack=…`
makes `dev-env.sh build` stop with the pin error before `git` runs.

### Error taxonomy

| Error | Where | Remedy the text gives |
|---|---|---|
| Usage error, exit 64 | agent | the accepted port range |
| Bind error, exit 69 | agent | the socket or port and the system error |
| Mode failure, exit 127 | `--exec-environment` | the file or executable and the system error |
| `ssh wrote more than N bytes of output`, status -1 | `GuestShell.run` result | the limit |
| `security wrote more than N bytes of output` | `GuestCredentials`, thrown | the limit |
| Cancelled wait | agent wait route, gRPC `cancelled` | none; the client dropped the call |
| Pin refused, exit 1 | `dev-env.sh` | the field and `swift package resolve` |

### Edge cases

- Environment values with newlines, `=` and spaces survive the file unchanged (NUL-separated).
- An empty environment gives an empty file and an empty environment for the process.
- `finish`, timeout and cancellation of `CallbackWait` at the same instant: exactly one outcome.
- A vmnet callback that arrives after the timeout: the reference is already stopped, nothing is stored.
- Output of exactly the limit is not flagged as cut.
- `launchctl print` output longer than a pipe buffer with the `program =` line first.

## Parallelization

| Pipeline | Repo | Scope | Expected files | Wave | Depends on | Marks | Status |
|---|---|---|---|---|---|---|---|
| W0 | . | stubs and contract tests for C-001, C-003, C-004, C-005 (`Dependencies`), C-006 (signature), C-007 (signature), C-008, C-011 (signature), C-017 | `Sources/parbake-agent/{AgentArguments,EnvironmentFile,AgentError,GuestProcess,AgentCommand,GUISession,SandboxService}.swift`, `Sources/RuntimeMacOS/{CallbackWait,HostProcess}.swift`, `Tests/ParbakeAgentTests/**`, `Tests/RuntimeMacOSTests/**`, `scripts/dev-env.sh`, `scripts/fixtures/dev-env/**`, `Taskfile.yml` (`lint:dev-env`) | 0 | — | — | merged (8245393) |
| PA | . | C-001–C-007, S-001–S-004 | `Sources/parbake-agent/**`, `Tests/ParbakeAgentTests/**`, `docs/specs/spec_guest_agent.md` | 1 | W0 | review | merged (744b994) |
| PR | . | C-008–C-011, S-005, S-006 | `Sources/RuntimeMacOS/{CallbackWait,GuestDHCPServer,MacOSVirtualMachine,HostProcess,GuestShell,GuestCredentials}.swift`, `Sources/container-runtime-macos/RuntimeEnvironment+Live.swift`, `Tests/RuntimeMacOSTests/**` | 1 | W0 | — | merged (92f4e47) |
| PC | . | C-012 | `Sources/parbake/AgentProbe.swift` (runs as the last step in PR's worktree: the file sets are disjoint, and a worktree of its own would cost one more cold build) | 1 | W0 | — | merged (92f4e47) |
| PS | . | C-013, S-007 | `scripts/package-e2e.sh`, `scripts/fixtures/package/**` | 1 | W0 | — | merged (7bccda6) |
| PD | . | C-014–C-017, S-008–S-010 | `scripts/dev-env.sh`, `scripts/fixtures/dev-env/**` | 1 | W0 | — | merged (45688a2) |
| PW | . | C-018 | `.github/workflows/release.yml`, `.github/workflows/announce.yml` | 1 | W0 | — | merged (c1e2f4f) |
| H1 | . | S-007 on the host | none (receipt outside the repo) | 2 | PS, PW | — | passed (run `20261202T170526Z-21f7e14d`) |
| H2 | . | S-001–S-003, S-005, S-008, S-009 on the host | none | 2 | PA, PR, PD | — | passed (2026-12-03) |

```mermaid
graph TD
  W0[W0 contract wave] --> PA[PA agent]
  W0 --> PR[PR runtime library]
  W0 --> PC[PC probe]
  W0 --> PS[PS package-e2e.sh]
  W0 --> PD[PD dev-env.sh]
  W0 --> PW[PW workflows]
  PS --> H1[H1 attended package run]
  PW --> H1
  PA --> H2[H2 attended guest run]
  PR --> H2
  PD --> H2
```

Critical path: W0 → PA → H2. Shippable after wave 1: every fix with its unit and self-tests green
in `task check`; wave 2 adds the host evidence for the paths no test reaches. Marks: `review` on PA
(the account switch and a file handed across a privilege boundary); no `hard` mark.

## Implementation Steps

### Contract wave (W0)

1. Agent stubs: `AgentError.usage`, `AgentArguments`, `EnvironmentFile`, `Launch.Dependencies` with
   the live default wired to today's behaviour, the new signatures of `GuestProcess.wait` and
   `AgentCommand.capture` with their callers adapted and behaviour unchanged. Contract tests for
   C-001, C-003, C-004 and C-005 wrapped in `withKnownIssue`.
2. Library stubs: `CallbackWait` (methods that fail), `captureLimit` and the two flags on
   `HostProcess` with no limit applied yet. Contract tests for C-008 and C-011 wrapped in `withKnownIssue`.
3. `scripts/dev-env.sh --self-test` with the guard of C-017 complete and each case reported as
   pending, the stubs under `scripts/fixtures/dev-env/`, and `lint:dev-env` in `Taskfile.yml`.
4. One commit; `task check` green.

### Pipeline PA (mark: review)

1. C-001, C-002: `AgentArguments.parse`, `AgentExit.code`, the `@main` type, the order of `main()`.
   Tests: the parse table; the exit mapping table; a process test that runs the built agent with
   `-5` and with `abc` and expects exit 64 and the text.
2. C-003: `EnvironmentFile`. Tests with a temporary `directory:` and the test's own uid: round trip
   with newline, `=`, empty value; mode 0400 and the directory's mode 1733; NUL and empty key
   refused; a symlink at the path refused; unterminated content refused; `sweep`.
3. C-004: the mode. Tests: the built agent run as a process with `/usr/bin/env` as EXECUTABLE
   prints exactly the entries and leaves no file; the four exit 127 cases; with `/bin/sh -c 'trap'`
   as EXECUTABLE, SIGPIPE is not ignored.
4. C-005: `Launch` with dependencies. Tests: the argument vector with `currentUID` 0 and fake
   dependencies, the no-`K=V` assertion, the missing agent path, the same-account vector unchanged.
5. C-005 cleanup: `GuestProcess` removes the file on spawn failure, on a throwing `start()` and at
   process end; the startup sweep. Tests through a fake `writeEnvironmentFile` that records a real temporary file.
6. C-006: the cancellable wait and the route's `cancelled` status. Tests: cancel a waiting task on
   a `sleep 30` process, it throws within a second and `waiterCount` returns; a second waiter gets the exit after `kill`.
7. C-007: the limit. Tests beside the existing `/usr/bin/head -c` cases: exactly 1 MiB, 1 MiB plus
   one; `GUISession.require` with a probe whose output exceeds the limit still succeeds.
8. `docs/specs/spec_guest_agent.md`: the root launch path, the agent's arguments and exit codes,
   the wait cancellation, in the present tense.

### Pipeline PR

1. C-008: `CallbackWait` with tests for each outcome, finish-before-wait, the three-way race, and "no task left".
2. C-010: `VsockAcceptor` internal and on `CallbackWait`. Tests without a VM through `finish` and
   `connection`: early connection, timeout, cancellation.
3. C-009, the seam: `GuestDHCPServer.Interface` with the live vmnet default; `start` still
   synchronous inside, behaviour unchanged. Test: a fake interface records start, callback and stop.
4. C-009, the wait: `start` async on `CallbackWait`, the stop on every failure path, the callers in
   `RuntimeEnvironment+Live.swift`. Tests with the fake: success, failure status, missing MAC, no
   callback (short injected timeout), callback after the timeout, cancellation, refused event
   callback; each failure asserts one stop call and no stored interface.
5. C-011, the runner: the limit in every spawn branch that captures, the two flags. Tests: at the
   limit, one byte over, 20 MiB with a small limit, status and `timedOut` unchanged.
6. C-011, the callers: `GuestShell.run`, `GuestCredentials`, the two golden-table rows.

### Pipeline PC

1. C-012: a bounded read loop in `AgentProbe`; no test target covers the probe, so the step builds
   the `parbake` product only.

### Pipeline PS

1. C-013: `cap_match`, the sandbox `TMPDIR`, and the six `grep -q` sites. Self-test: a case in
   `st_class` and one per step stub in `st_write_stubs` with a 1 MiB capture.
2. C-013: `e15_exec_guest`, `doc_has_exit_codes`, `ref_digest`. Self-test: a large-capture case
   for `e15` in the step stubs, a large fixture line for `self_test_docs`.

### Pipeline PD

1. C-014: `running_apiserver` captures first, then matches; the two self-test cases.
2. C-015: no delete in `up`, the write after the prompt and before the stop; the three self-test cases.
3. C-016: the two patterns and `--`; the fixture cases.
4. Remove the pending markers; the usage text names `--self-test`.

### Pipeline PW

1. C-018: the two `defaults` blocks and the digest step. No behavioural test exists for workflows;
   the step reads every `run:` block of both files once for a command that relies on a failing
   pipe, and runs nothing.

### Integration and review

- `task clean check` on the merged branch. Hub file `Package.resolved` is untouched (no dependency changes).
- One `/hex-review` with the security seat (hex.md: `Sources/RuntimeMacOS/**`,
  `Sources/container-runtime-macos/**`, `scripts/**`, `Taskfile.yml`).

### H1 (attended, human present, about 30 minutes)

`task e2e:package` on the merged branch, required by AGENTS.md for `scripts/package-e2e.sh` and
`release.yml`. Record the `RESULT` line, the run-id and the receipt path in Status.

### H2 (attended, human present, needs an installed bundle; stops the installed services)

1. `scripts/dev-env.sh status` with no services running (S-008).
2. `parbake agent install` of the branch's agent into a disposable bundle clone, then
   `scripts/dev-env.sh up -y` and a guest from that bundle.
3. `container exec --env TOKEN=s3cret --user runner <id> sleep 30`, and in the guest
   `ps -axww -o args | grep s3cret` and `ls /var/run/parbake-agent/env` as root (S-003).
4. In the guest: `parbake-agent -5`; a second `parbake-agent` on port 1024, then one more
   `container exec` to show the first agent still answers (S-001, S-002).
5. `container ls` shows the guest's address, proving the DHCP start (S-005, success path).
6. Interrupt a second `up`, then `scripts/dev-env.sh down`; the installed services run (S-009).

Record each result in Status before the branch goes to review.

## Dependencies

No new package or tool. `Package.swift` and `Package.resolved` do not change.

## Rollback Plan

Each pipeline is one or more commits on its own file set; reverting a pipeline's commits restores
its behaviour without touching another. The environment file is internal to the agent, so a
bundle built with an older agent keeps working with a newer plugin and the reverse.

## Risks

- **`sudo` refuses to run the agent binary, or `launchctl asuser` changes what the mode sees.**
  Only H2 proves the root path end to end. Mitigation: H2 step 3 runs before review; D1's second
  alternative is the fallback.
- **A bundle provisioned earlier carries the old agent.** The fix reaches a guest only after
  `parbake agent install` or a rebuilt bundle; the plugin's version check reports an agent that
  differs. The release notes say so.
- **`defaults.run.shell: bash` changes every step of two workflows** and is exercised only by the
  next release tag. Mitigation: PW step 1 reads every step.
- **The 8 MiB default cuts a legitimate large output.** No caller reads more than a few kilobytes
  today (SSH command results, `security` output); the limit is a parameter.
- **A stale state file** makes `down` start the installed services although the user stopped them
  after an interrupted `up`. `container system start` on running services is assumed harmless; H2
  step 6 shows it.

## Open Questions

- [NEEDS CLARIFICATION: Where does the environment file live?]
  Recommended: `/var/run/parbake-agent/env`, root-owned, mode 1733 — the target account can remove
  its own file and nothing else, nobody can list the directory, and `/var/run` is cleared at boot.
- [NEEDS CLARIFICATION: Does a cut capture fail the caller, or is it passed on with a flag?]
  Recommended: fail in `GuestShell` and `GuestCredentials` — both parse the output, and half an
  output parses wrong silently; status-only callers are unaffected (C-007).
- [NEEDS CLARIFICATION: Does `dev-env.sh` accept any GitHub repository as the pin, or the fork alone?]
  Recommended: `https://github.com/extra-code/container` alone — `build` runs `make` in the clone,
  AGENTS.md names that fork as the source, and `CONTAINER_SRC` covers every other source.

## Deferred findings

- Execution: captured output of the package run passes through a here-string file under `/private/var/tmp`
  (mode 0600, removed at once) where a pipe was. Accepted by the security seat's recommendation; the
  alternative is a file inside the run's sandbox.
- Execution: `VsockAcceptor` hands out the first of two early connections; before, the second replaced the
  first. Both callers use a listener once, so nothing relied on the old order.
- Execution: `EnvironmentFile` tests for a file or directory owned by another account are disabled; they need root.
- Execution: `scripts/coverage.sh --self-test` fails under a locale with a decimal comma (retro inbox,
  2026-11-27); the gates of this run used `LC_ALL=C`.
- Execution, not verified: the plugin duplicates the agent connection's descriptor without close-on-exec in
  `VsockAcceptor`; whether a child the plugin starts can inherit it was not checked.

- Review, security: the silent NAT fallback on a bootstrap message that cannot be decoded
  (`RuntimeEnvironment+Live.swift:76`) fails open. Fail the bootstrap, or log and continue?
- Review, spec: C-012 and C-018 have no test, and exit 69 and 70 of C-002 are covered by the
  mapping table and H2 only. Accepted here; a workflow lint is part of the gate work that is out of scope.
- Found while planning: `signal(SIGPIPE, SIG_IGN)` runs before `--controlling-terminal` today, so a
  job with a terminal inherits an ignored SIGPIPE. C-002 fixes the order for both modes.

## Checklist

- [x] W0 committed; `task lint` green (the full gate ran after the merges).
- [x] PA, PR, PC, PS, PD, PW merged; `task clean check` green.
- [x] Review done; security findings resolved.
- [x] H1: `RESULT pass` receipt recorded.
- [x] H2: the six checks recorded.

## Spec Deltas

Target: docs/specs/spec_guest_agent.md

- The root launch path passes the environment through a file and the `--exec-environment` mode.
- The agent's arguments and exit codes 64, 69, 70; the two modes run before any signal change.
- A cancelled wait answers with the gRPC status `cancelled`.

## Schedule log
