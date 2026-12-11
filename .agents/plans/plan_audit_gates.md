# Plan: gates from the rule audit

## Status

- State:   done
- Tier:    high
- Tier-grammar: 5
- Updated: 2026-12-11
- Next:    none — merged as PR #28
- Finalized: 2026-12-11 — five signed commits, release gate `task clean check` green, pushed; a sixth commit selects
  Xcode 27.2 in `ci.yml` and `release.yml` after the required check failed on the toolchain pin; merged 2026-12-11 as `dcfa4fd`
- Open questions: the three recommendations are accepted (run started 2026-12-11).
- Executed: W0 `1501e55`; PD `f160ca8`, PH `eb3a8e3`, PW `2d1c627`, PS `6cf8d65` merged in that order;
  feature branch `hex/audit-gates` from `main` `59c268f`, created by the human; pipelines ran in detached
  worktrees under `.agents/worktrees/` and merged by SHA.
- Execution, beyond the plan:
  - PW adds `.github/actionlint.yaml`: actionlint does not know the runner label `xcode-27`.
  - PW removes the cache step from the `release` job of `release.yml`, on the human's decision: zizmor
    reports `cache-poisoning` there. `ci.yml` keeps its cache.
  - PD splits `docs/package-troubleshooting.md`: the page-type check allows four `Error:` entries on a
    page, the page had six. Three moved to `docs/package-troubleshooting-services.md`; the text that
    `scripts/package-e2e.sh` compares stays in place.
  - `scripts/lint-docs.sh` runs the link check over `docs/` only: over `README.md` and `CONTRIBUTING.md`
    it reports the link to `LICENSE` as broken, which it is not.
  - `scripts/lint-shell.sh` decides "shell file" itself (extension or shebang) and exempts
    `scripts/fixtures/` from the header check; the CR, BOM and mode checks apply there.
  - `lint-boundaries.sh` declares `# Kind: TOOL`: its prologue is `set -euo pipefail`.
  - The comment baselines needed no regeneration after the merge; the three `--check` commands pass.
- Execution, measured: actionlint had 3 findings (`runner-label`), zizmor 1 (`cache-poisoning`), no
  ShellCheck finding in a `run:` body. `InternalImportsByDefault` needed 20 `public import` lines in
  `Sources/RuntimeMacOS` and no other edit.
- Execution, not shown: that a keychain read which needs interaction returns the same status with the
  `LAContext` form as with `kSecUseAuthenticationUIFail`. Probes against a temporary locked keychain gave
  the same results for both forms and no prompt; `errSecInteractionNotAllowed` appeared in neither.
- Reviewed: 731bf0c
- Integration gate: `task clean check` exit 0 at `731bf0c` under `LC_ALL=C` and under `LC_ALL=de_DE.UTF-8`.
- Review: eleven seats over `59c268f...731bf0c` (four pipeline seats, seams, two test-coverage seats, quality,
  security, docs, architecture; no cross-model pass: no second harness on `PATH`). Needs Work: no Block, 2 High
  (the doc comment of `AgentExit` attaches to an inserted import; `AGENTS.md` names an incomplete regenerate
  command), Warn findings on self-test coverage of the three new scripts, an empty file list passing
  `lint:sh` and `lint:swift`, two definitions of "shell file", missing links to the new troubleshooting
  page, and two ADR sentences the change makes false. Converged: every C- and S-ID is met.
- Fix passes: two. The first (`636bfe5`, `9b1522f`, `e4cb96b`, `1cb4357`, `b768b29`) fixed the findings of
  the review; a delta round over it found 1 High and 4 Warn, fixed in the second (`40fe692`). The second
  pass is covered by the gate, not by a review seat.
- Gate history: green at `731bf0c`, at `b768b29` and at `40fe692` (`task clean check` under `LC_ALL=C`, then
  `task check` under `LC_ALL=de_DE.UTF-8`; 588 tests in five runs passed, 3 skipped).
- H1: passed at `1855c1f`. `task e2e:package:candidate VERSION=0.2.3`, attended, with a local restore image.
  `RESULT pass ~/.parbake-e2e/receipts/20261211T140823Z-f8371727.json`, run-id `20261211T140823Z-f8371727`.
  Host-run note: off `main` the candidate task stops in `scripts/release.sh build` (`is not reachable from main`)
  before any service stops; the run used `RELEASE_ALLOW_NON_MAIN=1`.
- Deferred to the human:
  - Does a keychain read on a locked keychain without a UI session fail promptly with the `LAContext`
    form? Not shown. It concerns `parbake` in a team-signed build; the plugin does not call the preflight.
  - The pull request's own check shows whether the `xcode-27` runner reaches the rule registry and PyPI
    and has a `python3` the checks accept. The release job needs PyPI for zizmor and builds without a cache
    within `timeout-minutes: 60`; no run shows that time.
  - Do pages outside the repository link the three anchors that moved to
    `docs/package-troubleshooting-services.md`?
  - zizmor is pinned by version, not by hash, as `reuse` is.
  - Four public declarations of `RuntimeMacOS` have callers only inside the package; `package` access
    would drop two more `public import` lines.
  - `scripts/coverage.sh -h` and `scripts/release.sh -h` stop before the end of their header comments, as
    they did before this plan.
- Execution, open: `task fmt:swift` adds a blank line after `import GRPCCore` in
  `Sources/parbake-agent/AgentExit.swift` on a tree the strict lint accepts. The catalog rendering of
  the declaration comment in `packaging/describe/README.md` is not checked. The prose count is 119.

---

## Overview

**Author:** Christian Semmelmann, with an automated planning assistant
**Date:** 2026-12-11
**Scope:** small (1–3 days) · **Reversibility:** two-way door
**Related plan:** [plan_audit_behaviour_fixes.md](plan_audit_behaviour_fixes.md) (its "Out of scope" list names this work)
**Related ADRs:** none; no boundary decision is made here

## Objective

`task check` fails on the defect classes the rule audit found by reading: a compiler warning, a
format finding, a toolchain that is not the pinned one, a shell file outside the lint's file list, a
defect in a workflow, a published page without a type declaration, and a comment block that grows
past its cap.

## Scope

### In scope

- Swift: `swift format lint --strict`, warnings as errors, `.swift-version`, shared `swiftSettings`.
- Shell: `.shellcheckrc`, `.editorconfig`, the lint's file discovery, the script headers,
  `.gitattributes`, the locale failure of `scripts/coverage.sh --self-test`.
- Workflows: actionlint and zizmor over `.github/workflows/`, and a check that every workflow with a
  `run:` step sets `defaults.run.shell: bash`.
- Docs: the declaration, page-type, landing and link checks of the docs rule as a gate; the prose
  check as a report.
- Comments: the length ratchet and the linkage checks of the comment rule, with their baselines.
- `AGENTS.md` and `CONTRIBUTING.md`: the description of the gate.

### Out of scope

- The prose findings in published pages (118 at planning time), the two over-cap comment blocks,
  `try?` markers and `@unchecked Sendable` comments: the mechanical docs and comment cleanup.
- markdownlint: the toolchain has no Node runtime.
- The doc-example harness of the docs rule; `lint:e2e` keeps covering the quickstart commands.
- A test for the bounded `agent-probe` read (C-012 of the related plan): a behaviour test, not a gate.
- `scripts/shell-gate.sh` as a copy of the rule's script: the copy carries a licence notice this
  repository does not use. `lint:sh` implements the same checks in `Taskfile.yml`.
- The per-change Swift tell check (`k07.sh`) and API breakage checks.

## Technical Approach

### Measured at planning time (2026-12-11, `main` at `59c268f`, Swift 6.4.2, Xcode 27.2)

| Gate | Result when switched on |
|---|---|
| `swift format lint --strict` over `Sources` and `Tests` | 25 findings, 24 of them in five files; 20 in `Tests/RuntimeMacOSTests/` |
| `swift build --build-tests -Xswiftc -warnings-as-errors` | 2 warnings: `Sources/RuntimeMacOS/GuestCredentials.swift:50` (`kSecUseAuthenticationUIFail` is deprecated), `Tests/RuntimeMacOSTests/RuntimeLifecycleTests.swift:37` (optional in a string interpolation). No dependency warning; the flag does not conflict with the dependencies' build. |
| The three upcoming features plus the `StrictLanguageFeatures` guard | The compiler knows all four names. The build stops in `RuntimeMacOS` at the first error (`method cannot be declared public because its result uses an internal type`); the total is not measured. |
| ShellCheck 0.11.0 with the rule's four-key `.shellcheckrc` | 443 findings, all SC2310 (`enable=check-set-e-suppressed`); 319 in `scripts/package-e2e.sh`. Without that key: 0. |
| `shfmt -d` with the rule's `.editorconfig` and no style flags | 0 changed lines |
| `shfmt -f` discovery | 9 files; `git ls-files '*.sh'` finds 6 and misses `scripts/fixtures/dev-env/{container,git,launchctl}` |
| Docs checks over the 28 published pages | declaration 5, page type 1, landing 0, links 0, prose 118 |
| Comment census | 2 over-cap blocks, 24 lines; Swift is lexed, shell is not |
| `LC_ALL=de_DE.UTF-8 scripts/coverage.sh --self-test` | exit 1: `awk` prints `57,5%` where the expected table holds `57.5%` |
| Workflows with `defaults.run.shell: bash` | 2 of 5 (`release.yml`, `announce.yml`); `ci.yml`, `describe.yml` and `claim.yml` have `run:` steps without it |
| actionlint, zizmor | not measured; neither is in the toolchain. actionlint 1.7.9 is in the OCX index. |

### Key decisions

1. **Warnings as errors is a flag of the gate, not a manifest setting.** `task build` and `task test`
   pass `-Xswiftc -warnings-as-errors`; a plain `swift build` stays soft. Alternative:
   `.treatAllWarnings(as: .error)` in `Package.swift`, which also fails every local build on a
   warning. The flag is the form the rule names and keeps the edit loop usable.
2. **All three upcoming features, in one shared loop.** `ExistentialAny` and `MemberImportVisibility`
   through `swift package migrate`, `InternalImportsByDefault` by hand. Bound: import lines, `any`
   and access modifiers only. If `InternalImportsByDefault` needs more than that, the step leaves it
   out, keeps the other two and reports it as residue.
3. **`lint:sh` stays in `Taskfile.yml`.** It gains the rule's discovery, reads the style from
   `.editorconfig`, and runs the hygiene cells (CR, BOM, committed mode).
4. **The docs and comment checks come from the installed rule packages.** They are not tracked;
   `grim install` puts them under `.claude/skills/`, pinned by digest in `grimoire.lock`. A new task
   `lint:rules` installs them and runs them. It fails closed: a missing check script is an error.
5. **Prose reports, structure gates.** `lint:docs` fails on a declaration, page-type, landing or link
   finding and prints the prose findings without failing.
6. **The workflow gate is two tools and one script.** actionlint from the OCX `lint` group, with
   ShellCheck wired in for `run:` bodies; zizmor at `--min-severity medium --offline` through `uvx`
   with an exact version, as `reuse` runs; `scripts/lint-workflows.sh` for the shell default.

### Constitution deviations

None; the project names no constitution.

## Component Contracts

### Swift gate

- **C-001** `task lint:swift` runs `swift format lint --strict` over the files `git ls-files '*.swift'`
  lists and fails on any finding. The tree has none.
- **C-002** `task build` and `task test` pass `-Xswiftc -warnings-as-errors`. A warning in a target of
  this package fails `task check`. The tree builds and tests without a warning. The replacement for
  `kSecUseAuthenticationUIFail` keeps the behaviour: a keychain read that needs user interaction
  fails and shows no prompt.
- **C-003** `.swift-version` holds one exact patch version (`6.4.2`). `task lint:swift` compares it with
  the version `/usr/bin/swift --version` prints and, on a mismatch, fails with both versions and the
  file's name.
- **C-004** `Package.swift` applies shared settings in one loop over the regular, executable and test
  targets: `ExistentialAny`, `MemberImportVisibility`, `InternalImportsByDefault` and
  `.treatWarning("StrictLanguageFeatures", as: .error)`. No `enableUpcomingFeature` call stands
  outside the loop. A misspelt feature name fails the build.

### Shell gate

- **C-005** `.shellcheckrc` at the root holds `external-sources=true`, `source-path=SCRIPTDIR` and
  `enable=deprecate-which`, and one comment line that names the omitted `check-set-e-suppressed`. `task lint:sh` runs
  ShellCheck at default severity with that profile and passes.
- **C-006** `.editorconfig` at the root holds the shell style (four spaces, indented `case`).
  `task lint:sh` and `task fmt:sh` call `shfmt` without a style flag.
- **C-007** `task lint:sh` and `task fmt:sh` take their file list from `git ls-files -co --exclude-standard`,
  reduced to regular files and passed to `shfmt -f`. The three extensionless fixtures are in it, and a
  file name with a space is one entry.
- **C-008** Each script under `scripts/` states `# Kind:` and `# bash-floor: 3.2` in lines 2 to 8.
  `task lint:sh` fails for a shell file with a shebang and no such header. The help text each script
  prints with `-h` is unchanged.
- **C-009** `.gitattributes` holds `* text=auto eol=lf`. `task lint:sh` fails on a tracked shell file
  with a CR byte, a BOM, or a committed mode of 100644 and a shebang.
- **C-010** `task check` passes under a locale with a decimal comma (`LC_ALL=de_DE.UTF-8`).

### Workflow gate

- **C-011** `task lint:workflows` runs actionlint at default severity over `.github/workflows/`, with
  ShellCheck active for `run:` bodies: the task passes ShellCheck's path from the OCX `lint` group
  through `-shellcheck=`. A planted `run:` body with a ShellCheck error fails it.
- **C-012** `task lint:workflows` runs zizmor at `--min-severity medium --offline`, pinned to an exact
  version. The workflows have no finding at that floor.
- **C-013** `scripts/lint-workflows.sh` fails for a workflow that has a `run:` step and no
  `defaults.run.shell: bash`, naming the file. `--self-test` shows it red on a planted workflow and
  green on its twin. All five workflows pass.

### Docs and comment gate

- **C-014** `task lint:rules` runs `grim install` when the check scripts are missing or `grimoire.lock`
  is newer than the installation, then `lint:docs` and `lint:comments`. A failed install or a missing
  script fails the task with the cause.
- **C-015** `scripts/lint-docs.sh` runs the declaration, page-type, landing and link checks over the
  published pages (`docs/**/*.md`, `README.md`, `CHANGELOG.md`, `CONTRIBUTING.md`,
  `packaging/describe/README.md`) and fails on a finding. It prints the count of prose findings and
  does not fail on them. `--self-test` shows it red on a page without a declaration.
- **C-016** Every published page carries a `doc_type` declaration, and one where its type requires a
  tier. The page-type finding is fixed.
- **C-017** `.code-docs-length.json` and `.code-docs-linkage.json` hold the baselines. `task lint:comments`
  runs the census with `--check` and the linkage checks `ids` and `pointers` with `--check`. A Swift
  comment block that grows past its cap fails it.

### Composition and documentation

- **C-018** `task lint` runs, besides today's tasks, `lint:workflows`. `task check` runs `lint`,
  `lint:rules`, `sign` and `test`. `task check:release` runs `lint`, `sign` and `test`. The
  release build calls it in both places that call `task check` today: the `release` job of
  `.github/workflows/release.yml` and `scripts/release.sh` in its worktree (open question 3).
- **C-019** `AGENTS.md` › "Verification" and the task table of `CONTRIBUTING.md` describe the gate as it
  runs: the new tasks, `.swift-version`, the two profiles, and `grim install` as a precondition of
  `lint:rules`.
- **C-020** Every new tracked file passes `reuse lint`, by an SPDX header or an entry in `REUSE.toml`.

## User-Experience Scenarios

- **S-001** A developer adds an unused variable and runs `task check` → it fails in the build with the
  compiler's `error:` line for that variable. (C-002)
- **S-002** A developer writes two statements on one line with a semicolon → `task lint` fails in
  `lint:swift` with the file, line and rule name; `task fmt` or a manual edit clears it. (C-001)
- **S-003** The host's Xcode update brings another Swift patch → `task lint` fails in `lint:swift` with
  `the toolchain is Swift X.Y.Z, .swift-version pins 6.4.2`; the fix is a one-line change of
  `.swift-version`. (C-003)
- **S-004** A developer adds an extensionless shell fixture with a tab indent → `lint:sh` reports the
  `shfmt` diff for it. (C-006, C-007)
- **S-005** A developer adds a script without the header lines → `lint:sh` names the file and the
  missing header. (C-008)
- **S-006** A developer adds a `run:` step with an unquoted expansion to a workflow → `lint:workflows`
  fails with the ShellCheck code and the workflow line. (C-011)
- **S-007** A developer adds a workflow without `defaults.run.shell` → `lint:workflows` names the file.
  (C-013)
- **S-008** A developer adds a page under `docs/` without a declaration → `lint:docs` names the page and
  the rule; the prose count is printed and does not fail. (C-015)
- **S-009** A developer extends a doc comment from 10 to 14 lines → `lint:comments` fails with the file
  and the new count. (C-017)
- **S-010** A fresh clone runs `task check` without `grim install` → `lint:rules` installs the rule
  packages, then runs. Without network it fails with the install error, not with a pass. (C-014)
- **S-011** A developer runs `task check` in a shell with a German locale → it passes. (C-010)

### Error taxonomy

| Failure | Message names | Remedy |
|---|---|---|
| Compiler warning | file, line, warning text | fix the code |
| Format finding | file, line, rule | `task fmt`, or edit |
| Toolchain mismatch | both versions, `.swift-version` | bump the file in its own change |
| ShellCheck finding, `shfmt` diff | file, line, code or diff | fix the script, or `task fmt:sh` |
| Shell file without header, wrong mode, CR or BOM | file, the missing item | add or fix it |
| `.swift-version` missing or not `X.Y.Z` | the file and its content | write the exact patch version |
| Workflow finding | workflow, line, tool and code | fix the workflow |
| Page without declaration, broken anchor | page, rule ID | add the declaration, fix the link |
| Comment over cap | file, count, baseline | shorten or split the comment |
| Rule packages not installable, or a check script missing after the install | the `grim` error, or the script's path | restore network or registry access; run `grim install` |
| zizmor not fetchable | the `uvx` error | restore network access |
| Comment baseline missing or unreadable | the baseline's path | restore it from git |

### Edge cases

- A file name with a space in the shell file list.
- A workflow with no `run:` step (`uses:` only): the shell-default check passes it.
- A page under `.agents/` or `.claude/`: outside the docs gate.
- `grimoire.lock` changed and the installation is older: `lint:rules` reinstalls.
- actionlint without a ShellCheck binary passes `run:` bodies silently; the planted failure of C-011
  guards that.

## Parallelization

| ID | Repo | Scope | Expected files | Wave | Depends on | Marks | Status |
|---|---|---|---|---|---|---|---|
| W0 | . | Task stubs and composition: C-018, C-020; the task shells of C-001, C-002, C-003, C-005 to C-009, C-011, C-012, C-014, C-015, C-017 | `Taskfile.yml`, `ocx.toml`, `ocx.lock`, `REUSE.toml` | 0 | — | — | merged |
| PS | . | C-001, C-002, C-003, C-004; S-001, S-002, S-003 | `Package.swift`, `.swift-version`, `Sources/**`, `Tests/**` | 1 | W0 | hard, review | merged |
| PH | . | C-005, C-006, C-007, C-008, C-009, C-010; S-004, S-005, S-011 | `.shellcheckrc`, `.editorconfig`, `.gitattributes`, `scripts/coverage.sh`, `scripts/dev-env.sh`, `scripts/lint-boundaries.sh`, `scripts/package-e2e.sh`, `scripts/package.sh`, `scripts/release.sh`, `scripts/lint-shell.sh` | 1 | W0 | — | merged |
| PW | . | C-011, C-012, C-013; S-006, S-007 | `scripts/lint-workflows.sh`, `.github/workflows/*.yml`, `.github/actionlint.yaml` | 1 | W0 | — | merged |
| PD | . | C-014, C-015, C-016, C-017, C-019; S-008, S-009, S-010 | `scripts/lint-docs.sh`, `docs/**`, `README.md`, `CHANGELOG.md`, `CONTRIBUTING.md`, `packaging/describe/README.md`, `AGENTS.md`, `.code-docs-length.json`, `.code-docs-linkage.json` | 1 | W0 | — | merged |

```mermaid
graph TD
    subgraph "Wave 0"
        W0[W0 task stubs]
    end
    subgraph "Wave 1"
        PS[PS Swift gate]
        PH[PH shell gate]
        PW[PW workflow gate]
        PD[PD docs and comment gate]
    end
    W0 --> PS
    W0 --> PH
    W0 --> PW
    W0 --> PD
    PS --> I[Integration gate and review]
    PH --> I
    PW --> I
    PD --> I
    I --> H1[H1 candidate package run, attended]
```

Critical path: W0 → PS → integration → H1.
Shippable after wave: 1 — the full gate; no wave ships alone, because W0 turns `task lint` red until
the pipelines land.

C-018 spans three pipelines: W0 writes the tasks, PH changes the call in `scripts/release.sh`, PW the
call in `release.yml`. `Package.resolved` is in no pipeline; no step changes it.

## Implementation Steps

### Contract wave (W0)

1. `ocx.toml`: add `actionlint = "ocx.sh/actionlint/actionlint:1.7.9"` to `[group.lint.tools]`; regenerate
   `ocx.lock` with `ocx lock`. `Taskfile.yml`: add the vars for actionlint, zizmor (`uvx --from
   'zizmor==<exact version>'`, the newest release at execution time) and a shell file list from
   `shfmt -f`; remove `-i 4 -ci` from `SHFMT`; add `-Xswiftc -warnings-as-errors` to `build`, `test` and
   the `--show-bin-path` calls that must match them; rewrite `lint:swift` (strict, git file list,
   version comparison); add `lint:workflows`, `lint:rules`, `lint:docs`, `lint:comments` and
   `check:release`; compose `lint` and `check` as C-018 says. `lint:sh` calls `scripts/lint-shell.sh`
   for the header and hygiene checks, `lint:workflows` calls `scripts/lint-workflows.sh`, `lint:docs`
   calls `scripts/lint-docs.sh`; those three scripts do not exist yet. `REUSE.toml`: add
   `.swift-version`, `.shellcheckrc`, `.editorconfig`, `.code-docs-length.json`,
   `.code-docs-linkage.json`. No step feedback; `task lint` is red after this commit by design.

### Pipeline PS (marks: hard, review)

1. Write `.swift-version` (`6.4.2`). Fix the two compiler warnings. In `GuestCredentials.swift` replace
   `kSecUseAuthenticationUIFail` with an `LAContext` whose `interactionNotAllowed` is true, passed as
   `kSecUseAuthenticationContext`; add or extend a test under the `.keychain` tag that shows a read
   without interaction still fails without a prompt. Feedback: `/usr/bin/swift build --build-tests
   -Xswiftc -warnings-as-errors`, then the filtered keychain test; then `task lint:swift` with
   `.swift-version` set to `0.0.0` fails with both versions, and the file is restored (C-003, S-003).
2. Clear the 25 strict format findings: run `task fmt:swift`, then fix by hand what remains. Feedback:
   the strict lint over the git file list exits 0.
3. Add the shared loop to `Package.swift` with `ExistentialAny`, `MemberImportVisibility` and the
   `StrictLanguageFeatures` guard (`let package` becomes `var package`). Run `swift package migrate` for
   the two features, then fold any per-target literal it wrote back into the loop. Feedback: the
   build with warnings as errors, then `/usr/bin/swift test`; then a misspelt feature name in the loop
   fails the build, and the name is restored (C-004). `swift package migrate` leaves `Package.resolved`
   as it is; check with `git status`.
4. Add `InternalImportsByDefault` to the loop and write `public import` where a public declaration
   exposes an imported type. Keep to the bound of key decision 2. Feedback: the build and tests as in
   step 3, plus `scripts/lint-boundaries.sh`. Its patterns allow an access modifier before `import`; if
   it fails all the same, report it as residue, because the script belongs to PH.

### Pipeline PH

1. Write `.shellcheckrc` and `.editorconfig` (the rule's templates, with the outcome of open question
   2), and `* text=auto eol=lf` in `.gitattributes` beside the `ocx.lock` line. Feedback: ShellCheck and
   `shfmt -d` over the nine files exit 0; in a scratch copy of the tree, a tab-indented extensionless
   shell file whose name holds a space appears in the file list and in the `shfmt` diff (C-007, S-004).
2. Add `# Kind: TOOL` (or `GATE` for a script whose output is the violation) and `# bash-floor: 3.2` to
   lines 2 to 8 of the six scripts. `coverage.sh`, `lint-boundaries.sh` and `release.sh` print their help with `sed -n 'A,Bp' "$0"`: move
   those ranges with the header. Compare the `-h` output of all six before and after.
   Feedback: each script's `--self-test`.
3. Write `scripts/lint-shell.sh` in the shape of `scripts/lint-boundaries.sh`: the header check, the CR
   and BOM check and the committed-mode check over the `shfmt -f` list, with `--self-test` that plants
   each violation. Feedback: its self-test.
4. `scripts/coverage.sh`: run the aggregation under `LC_ALL=C`. `scripts/release.sh`: call
   `task check:release` in the worktree and name it in the header comment. Feedback: `LC_ALL=de_DE.UTF-8 scripts/coverage.sh --self-test`
   and `scripts/release.sh --self-test`.

### Pipeline PW

1. Write `scripts/lint-workflows.sh` with `--self-test` (C-013), in the shape of
   `scripts/lint-boundaries.sh`. Add `defaults.run.shell: bash` to `ci.yml`, `describe.yml` and
   `claim.yml`. In `release.yml`, the `release` job runs `task check:release` (C-018). `ci.yml` gets no
   install step: `lint:rules` installs through the `grim` that `ocx.toml` puts on `PATH`. Feedback: its
   self-test, then the real run over the five workflows.
2. Run actionlint with ShellCheck active and zizmor at the stated floor over the five workflows.
   Record the counts by rule in the step result. Fix each finding in the workflow. Bound: local edits
   to a step; a finding that needs a job split or a change of the `publish` job's permissions is
   reported as residue, not fixed. Plant a `run:` body with a ShellCheck error in a scratch copy and
   watch actionlint fail on it. Feedback: both tools exit 0 on the tree.

### Pipeline PD

1. Write `scripts/lint-docs.sh` with the page list, the four gating checks, the prose count and
   `--self-test` (C-015). Call the checks with `python3` from `.claude/skills/docs-quality-reference/checks/`;
   `links_raw.py` takes `--root docs`. Feedback: its self-test.
2. Backfill the five missing declarations and fix the page-type finding. Feedback: `scripts/lint-docs.sh`
   exits 0.
3. Write the two baselines with the comment rule's `--update FILE --allow-regression` form; run the
   linkage `--discover` first and record its verdict in the step result. Feedback: the three `--check`
   commands exit 0; in a scratch copy, a doc comment grown from 10 to 14 lines makes the census
   `--check` exit 1 (C-017, S-009).
4. Update `AGENTS.md` › "Verification" and `CONTRIBUTING.md` (C-019). Feedback: `grep` finds
   `lint:workflows`, `lint:rules`, `check:release` and `.swift-version` in both files.
5. Exercise `lint:rules` (C-014, S-010). The pipeline's worktree has no installed rule packages, so
   `task lint:rules` there installs them and then runs. Then: with `grim` off `PATH` and the installed
   checks moved aside, the task fails with the install error; with one check script removed after
   the install, it fails naming the script. A defect in the task's logic is fixed in `Taskfile.yml` by
   the orchestrator, because the file belongs to W0.

### Integration and review

Merge PS, PH, PW, PD. Integration gate: `task clean check`, once under `LC_ALL=C` and once under
`LC_ALL=de_DE.UTF-8`. Regenerate the two comment baselines after the merge, since PS changes `Sources/**` while PD writes
them. One review call over the range. PS gets its own seat. A security seat covers `Taskfile.yml`,
`scripts/**`, `.github/workflows/release.yml` and `Sources/RuntimeMacOS/GuestCredentials.swift`.

### H1 (attended, human present, about 30 minutes with a local restore image)

`task e2e:package:candidate VERSION=<next patch version>`: the plan changes the built binaries,
`scripts/package.sh`, `scripts/package-e2e.sh`, `scripts/release.sh` and the workflows. Pass
`PKG_E2E_RESTORE_IMAGE` when a local image exists. Record the `RESULT` line, the run-id and the
receipt path in this Status block. Ask the human before the run starts; it never runs in an
unattended loop.

## Dependencies

- actionlint 1.7.9 from the OCX index; zizmor from PyPI through `uvx`; the rule packages through
  `grim install` (registry access in CI).
- The `xcode-27` runner image carries Swift 6.4.2; C-003 fails the gate when it does not.

## Rollback Plan

Each gate is a task in `Taskfile.yml`: removing its line from `lint` or `check` switches it off. The
Swift source changes of PS (imports, `any`) stay valid without the settings loop.

## Risks

| Risk | Mitigation |
|---|---|
| CI runs code from the rule packages. | Pinned by digest in `grimoire.lock`; the release build does not run it (C-018). |
| A runner image update changes the Swift patch and turns every PR red. | The message names the one-line fix (S-003); open question 1 decides fail or warn. |
| `InternalImportsByDefault` needs more than import edits. | The bound in key decision 2; residue instead of a wider change. |
| The keychain flag replacement changes when a prompt appears. | A test under the `.keychain` tag; PS carries the `review` mark; H1 builds a bundle with `--keychain`. |
| A header line shifts a script's help range. | The before-and-after comparison in PH step 2 and each self-test. |
| zizmor findings in `release.yml` need structural changes. | The bound in PW step 2. |
| `grim install` in CI needs registry access that the runner lacks. | The pull request's own check run shows it; `lint:rules` fails closed. |

## Open Questions

1. [NEEDS CLARIFICATION: a toolchain that differs from `.swift-version` — fail or warn?]
   Recommended: fail — a pin that only warns is not read, and the fix is one line in its own change.
2. [NEEDS CLARIFICATION: `.shellcheckrc` with or without `enable=check-set-e-suppressed`?]
   Recommended: without — the key yields 443 SC2310 findings, 319 of them in `scripts/package-e2e.sh`.
   The scripts call functions in conditions on purpose and check every call; each edit there needs an
   attended package run. The file states the omission in one line.
3. [NEEDS CLARIFICATION: do the docs and comment gates run in the release build?]
   Recommended: no — `task check:release` leaves `lint:rules` out. The tagged commit is on `main` and
   passed `task check` there; the release worktree has no installed rule packages, and the release
   build then runs no code from them.

## Deferred findings

- Not measured at planning time: the findings of actionlint and zizmor, and the number of edits
  `InternalImportsByDefault` needs.
- Found while planning, in the installed rules and not in this repository: `nav_depth.py` fails under
  `python3 -I`; the documented `links_raw.py --root docs docs` exits 2; the SH-CORE-05 mode cell does
  not parse in the macOS `awk`. `scripts/lint-docs.sh` and `scripts/lint-shell.sh` use forms that run
  here.
- The docs rule's markdownlint step and example harness stay open (see "Out of scope").

## Checklist

- [ ] W0 committed.
- [ ] PS, PH, PW, PD merged; residue recorded.
- [ ] Integration gate green under both locales.
- [ ] Review call done; findings fixed or deferred.
- [x] H1 passed; `RESULT` line recorded.

## Spec Deltas

None; the plan changes no specified behaviour.
