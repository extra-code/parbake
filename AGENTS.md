# Parbake — agent context

Parbake is `container-runtime-macos`, a runtime plugin for Apple `container` that boots
ephemeral macOS guests on Apple silicon through Virtualization.framework: each container
boots its own instance of a macOS VM bundle, and the instance is discarded with the container.

## Product

- **What:** the macOS counterpart to `container-runtime-linux`. `container run --runtime
  container-runtime-macos` boots a macOS guest whose lifetime is the container's.
- **Users:** Mac mini CI hosts whose CI executors start macOS jobs through this runtime;
  developers testing macOS guests locally.
- **Related repos:** apple/container, through the fork
  [extra-code/container](https://github.com/extra-code/container) (tag `parbake-a15b4609`, the
  runtime-plugin hooks this plugin builds against); apple/containerization.
- **Research keywords:** Virtualization.framework, `VZMacOSBootLoader`, `VZMacHardwareModel`,
  `VZMacMachineIdentifier`, `VZMacGuestProvisioningOptions`, IPSW restore image, APFS
  `clonefile`, virtio vsock, virtiofs, container runtime plugin, XPC.

## Setup

Run `grim install` once after cloning and again after every change to `grimoire.lock`. It installs
the skills, rules, bundles and MCP server that `grimoire.toml` declares into `.claude/`,
`.agents/skills/` and `.mcp.json`. Git ignores the installed skills, rules and `.mcp.json`;
`grimoire.toml` and `grimoire.lock` are tracked.

`grimoire.lock` pins every artifact to a digest, so a new release never arrives on its own. Run
`grim status --check` now and then: it reports `update_available` for every artifact whose
declared tag has moved. `grim update` then pulls the new versions and rewrites `grimoire.lock`.
Review the lock diff and commit it on its own.

`.claude/agents/hex-*.md` and `.agents/memory/hex.md` are tracked project configuration: the
model and effort per hex worker class, and the hex pointers. `/hex-init` changes them; a fresh
clone needs only `grim install`.

## Verification

Run `task check` before considering a change complete: it runs `lint`, `lint:rules`, `sign` and `test`.
`task check:release` runs the same without `lint:rules`; the release build uses it. `task build` and
`task test` fail on a compiler warning. `sign` signs three executables. The plugin and `parbake` carry the
virtualization entitlement; `parbake-agent` is signed without it.
`task` and the lint tools come from OCX (`ocx.toml`); `task setup` renders the toolchain. In a hex run (a
/hex-execute pipeline or step), the run's integration and release gates satisfy "verify before
commit"; commits use `--no-verify`.

- Agent shells: run the gate as `env -u OCX_GLOBAL -u OCX_BINARY_PIN -u __OCX_ENV_STATE task check`. With
  `OCX_GLOBAL=1` the OCX calls cannot see the project's `ocx.toml` groups and fail with `unknown group 'lint'`.
  A single lint tool runs as `ocx exec -g lint <tool> -- <tool> …`; without `-g lint` it exits 65.
- Coverage: `task coverage` prints line coverage per module. It reports only and sets no threshold.
- Selective tests: `/usr/bin/swift test --filter <Suite or Suite/test>`; `task test` runs the
  full suite. The process tests of `ParbakeAgentTests` run the built `parbake-agent`: run
  `/usr/bin/swift build --product parbake-agent` before a filtered `swift test`.
- Gated tests need host features and skip without them: a usable login keychain (tag `.keychain`),
  `/usr/bin/hdiutil` (`.hdiutil`) and macOS 27 for ASIF (`.asif`).
- Fresh gate: `task clean check`.
- Formatting: `task fmt` (swift-format with `.swift-format`, shfmt with the style of `.editorconfig`).
- Pins: `.swift-version` holds the lowest Swift patch version. `lint:swift` fails on an older patch and on another minor version. The workflows select the Xcode that ships exactly that version. `Package.swift` enables the upcoming and experimental
  Swift features for every target in one loop.
- Shell: a new script carries the `# Kind:` and `# bash-floor: 3.2` header lines after the SPDX lines.
  `lint:workflows` requires `defaults.run.shell: bash` in every workflow with a `run:` step;
  `.github/actionlint.yaml` declares the runner labels actionlint accepts.
- Docs and comments: a published page (`docs/**`, `README.md`, `CHANGELOG.md`, `CONTRIBUTING.md`,
  `packaging/describe/README.md`) declares `doc_type` in its first 12 lines; a tutorial, how-to or landing page also declares `doc_tier`, and
  the page-type check allows four `Error:` entries on a page. `lint:docs` checks links under `docs/` only. `lint:rules` runs `grim install` first when the
  checks are missing or `grimoire.lock` is newer than the installation, so the first run needs network. It then runs
  `lint:docs` and `lint:comments`. Nobody edits `.code-docs-length.json` or `.code-docs-linkage.json` by hand. Refresh the length baseline with
  `python3 .claude/skills/code-docs-reference/checks/comment_census.py --root . --update .code-docs-length.json`;
  raising a count needs `--allow-regression`.
- Licence headers: a new source file starts with the two SPDX lines; `task lint` runs `reuse lint`.
- Generated files: `Package.resolved` is never edited by hand; regenerate it with
  `/usr/bin/swift package resolve`, only when `Package.swift` changes.
- Not covered: booting a guest (`scripts/dev-env.sh up`, then `run`). It is manual, needs an
  installed VM bundle, and stops the installed container services. For the package path,
  `task e2e:package` scripts the run and writes a receipt.
- Package e2e: a change to `packaging/**`, `scripts/package.sh`, `scripts/package-e2e.sh`, the `container`
  pin in `Package.resolved` or `.github/workflows/release.yml` needs `task e2e:package` (published path), or
  `task e2e:package:candidate VERSION=X.Y.Z` when the package content changed.
- Package docs: the package does not ship `docs/**`, so a docs change needs no package run. `task check`
  compares `docs/quickstart.md` and `docs/package-troubleshooting.md` with what `scripts/package-e2e.sh`
  runs (`lint:e2e`); a changed quickstart command changes that script, which needs the run.
- The package run is attended: it stops the stock services and takes about 30 minutes. Ask the user
  before you start it, and never start it in an unattended loop.
- Report the `RESULT pass|fail|refused <receipt>` line, the run-id and the receipt path (under
  `~/.parbake-e2e/receipts/`) in the plan Status or the PR description. Never report the receipt content.
- Host-run defects: record each defect found on the host in the checklist record or the plan Status
  before the branch goes to review.

## Git

- Commits are SSH-signed through the local git config; never bypass signing. The signing key must be
  loaded in `ssh-agent`, because an agent commit cannot answer a passphrase prompt.
- Commit messages: a subject line plus bullet points, essentials only. What changed, never why.
- No AI attribution: no `Co-Authored-By` trailer, no tool footer.
- Agents never push, tag, or create branches or remotes; they propose the exact command. One exception:
  a goal prompt that the human pasted may name a `hex/<slug>` branch, and the session creates it.
- Retro inbox entries (`.agents/retro/inbox/`) are local input for `/hex-retro`; never stage or commit them.
- History rewrites: check every commit of the new series for host identifiers (`git log -p <base>..<new>`), not
  only the tip. Copy out a file the rewrite untracks but keeps local first: `git reset --hard` onto the rewrite
  deletes it.

## Documentation and code

Describe current behaviour in the present tense. No history, no migration notes, no rationale
outside `docs/adr/`. When in doubt, cut.

No details about other projects anywhere in this repository — code, docs, ADRs, specs, plans,
commit messages, and the agent files themselves (`AGENTS.md`, `CLAUDE.md`, `.agents/`). The only projects named are the Apple projects this one depends on
(apple/container, apple/containerization, Apple frameworks), the fork extra-code/container and OCX. Describe what this runtime offers or
needs, not which other tool uses it.

## Conventions

| Artifact | Home | Filename |
|---|---|---|
| ADR | `docs/adr/` | `adr_NNNN_<topic>.md` (MADR) |
| Spec | `docs/specs/` | `spec_<name>.md` |
| Plan | `.agents/plans/` | `plan_<task>.md` |
| Research | `.agents/research/` | `research_<topic>.md` |
| Goal | `.agents/goals/` | written by `/hex-loop` |

Shape follows the documents already in each home; the shipped hex templates are the fallback only.

Before writing an open item into a plan Status, confirm it at its source: the plan's row table and the code for a
finding, later entries of a decisions log for a decision, and `ocx --remote index list` for a published tag (without
`--remote` it reads a local cache).

## Architecture rules

- The package builds against apple/container `1.7.1` plus the runtime-plugin commits on branch
  `parbake`: tag `parbake-a15b4609` of the extra-code/container fork, pinned by revision in `Package.swift`.
  `Package.swift` pins containerization 0.54.0, the version the fork pins.
  `container run --runtime container-runtime-macos` needs the CLI built from that revision;
  `scripts/dev-env.sh build` builds it in `.build/dev-env/container` (`CONTAINER_SRC` overrides it).
- Imports: no AppKit outside `Sources/parbake/Setup.swift`; `parbake-agent` imports neither
  `RuntimeMacOS` nor `Virtualization`; `ParbakeVersion` is the shared leaf (ADR 0009).
- `config.toml` sets every `[runtimeConfig]` flag to `false`: no kernel, no init image, no image
  snapshot.
- The plugin keeps its own copies of the runtime XPC helpers instead of making apple/container's
  public.
- A macOS guest cannot start VMs: nested virtualization exists only for Linux guests. Linux
  services a macOS job needs run on the host.
- At most two macOS guests run per host (Virtualization.framework limit).

Security-sensitive paths:

- `container-runtime-macos.entitlements`, `Taskfile.yml` — code signing with
  `com.apple.security.virtualization`.
- `Sources/container-runtime-macos/**` — XPC routes; the plugin runs in the user's launchd domain.
- `Sources/RuntimeMacOS/**` — VZ device configuration, bundle cloning, guest access.
- `.github/workflows/release.yml` — the `publish` job is the only step with write permissions.
- `scripts/**` — `dev-env.sh` stops and restarts the installed container services.
- `Sources/parbake/**` — the image tool; `parbake create` downloads restore images (`--restore-image`) and builds bundles (`--replace`).

## Scratch

Build output goes to `.build/`, `task package` stages the OCX package in `.build/package/`, and `dev-env.sh` clones and builds the pinned apple/container fork in
`.build/dev-env/container`. `parbake create` (also with `--restore-image` or `--replace`) writes the restore-image cache to
`~/Library/Caches/parbake` and the default bundle to `~/VM.bundle`, or both under `$PARBAKE_HOME`;
`dev-env.sh` keeps the data of the development container services in `~/.container-macos-dev`. `HOME` is not redirected.

<!-- hex:start -->
Swarm memory: `.agents/memory/hex.md` (search upward; pointers + preferences).
Commands: `/hex-init`, `/hex-discuss`, `/hex-loop`, `/hex-plan`, `/hex-execute`, `/hex-review`, `/hex-architect`, `/hex-finalize`.
<!-- hex:end -->
