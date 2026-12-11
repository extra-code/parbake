#!/bin/bash
# SPDX-FileCopyrightText: 2026 Christian Semmelmann
# SPDX-License-Identifier: Apache-2.0
# Kind: TOOL
# bash-floor: 3.2

# Checks that every workflow with a `run:` step sets `defaults.run.shell: bash` at workflow level.
#
# Usage: lint-workflows.sh [--self-test] [ROOT]
#
# Checked under ROOT/.github/workflows/*.yml and *.yaml. A workflow with no `run:` step passes.
# Every violation prints `file: reason` and the exit status is 1. The exit status is 2 when the
# directory is missing or holds no workflow file, and for an unknown option.
# Line-based, no YAML parser: block style only, no flow maps, anchors or tabs. A `run:` key, quoted
# or not, with its value on the same line or the following lines counts as a step, except as the child
# of a `defaults:` key. A `run:` text inside a block scalar or an input named `run` counts as a step:
# a false failure. A step written as a flow map (`- {run: x}`) is missed: a false pass.
#
# --self-test plants workflows in a temporary directory, expects exit 0 on the green ones
# and exit 1 with the violation line on the red ones.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# header: prints the leading comment block from its first text line, without the `# `.
header() {
    awk 'NR >= 7 { if ($0 !~ /^#/) exit; sub(/^# ?/, ""); print }' "$0"
}

# scan FILE: prints "run" when the file has a run step and "default" when it has the
# top-level defaults.run.shell: bash block.
scan() {
    awk '
        function indent(s) { match(s, /^ */); return RLENGTH }
        /^[[:space:]]*(#.*)?$/ { next }
        { wasdef = isdef; isdef = ($0 ~ /^[[:space:]]*defaults:[[:space:]]*(#.*)?$/) }
        /^[[:space:]]*(-[[:space:]]+)?["\047]?run["\047]?:[[:space:]]+[^[:space:]#]/ { run = 1 }
        !wasdef && /^[[:space:]]*(-[[:space:]]+)?["\047]?run["\047]?:[[:space:]]*(#.*)?$/ { run = 1 }
        /^[^[:space:]]/ { state = 0 }
        /^defaults:[[:space:]]*(#.*)?$/ { state = 1; next }
        state == 2 && indent($0) <= runindent { state = 1 }
        state == 1 && /^[[:space:]]+run:[[:space:]]*(#.*)?$/ { state = 2; runindent = indent($0); next }
        state == 2 && /^[[:space:]]+shell:[[:space:]]+["\047]?bash["\047]?[[:space:]]*(#.*)?$/ { dflt = 1 }
        END {
            if (run) print "run"
            if (dflt) print "default"
        }
    ' "$1"
}

# check ROOT: prints violations, returns 1 when there are any, 2 without the directory or files.
check() {
    local root="$1" dir failed=0 seen=0 file facts
    dir="${root}/.github/workflows"
    if [[ ! -d "${dir}" ]]; then
        printf '%s: no workflows directory\n' "${dir}" >&2
        return 2
    fi
    for file in "${dir}"/*.yml "${dir}"/*.yaml; do
        [[ -f "${file}" ]] || continue
        seen=1
        facts="$(scan "${file}")" || return 2
        case "${facts}" in
            *run*)
                case "${facts}" in
                    *default*) ;;
                    *)
                        printf '%s: has a run: step and no workflow-level defaults.run.shell: bash\n' "${file}"
                        failed=1
                        ;;
                esac
                ;;
        esac
    done
    if [[ "${seen}" -eq 0 ]]; then
        printf '%s: no workflow files (*.yml, *.yaml)\n' "${dir}" >&2
        return 2
    fi
    return "${failed}"
}

# Writes the workflow $2 (name) with the body from stdin below $1.
write_workflow() {
    mkdir -p "$1/.github/workflows"
    cat >"$1/.github/workflows/$2"
}

# expect_status DESCRIPTION WANT ROOT [MESSAGE]
expect_status() {
    local description="$1" want="$2" root="$3" message="${4:-}" got=0 out
    out="$(check "${root}" 2>&1)" || got=$?
    if [[ "${got}" -ne "${want}" ]]; then
        printf 'self-test FAILED: %s: exit %s, want %s\n%s\n' "${description}" "${got}" "${want}" "${out}" >&2
        return 1
    fi
    if [[ -n "${message}" && "${out}" != *"${message}"* ]]; then
        printf 'self-test FAILED: %s: output lacks "%s"\n%s\n' "${description}" "${message}" "${out}" >&2
        return 1
    fi
    printf 'self-test ok: %s\n' "${description}"
}

# expect_red DESCRIPTION ROOT NAME: exit 1 with the violation line for the workflow NAME.
expect_red() {
    expect_status "$1" 1 "$2" "$2/.github/workflows/$3: has a run: step and no workflow-level defaults.run.shell: bash"
}

self_test() {
    local status=0 root got out
    WORK="$(mktemp -d)" || return 1
    trap 'rm -rf "${WORK}"' EXIT

    out="$(header)"
    if [[ "${out}" != *"--self-test plants workflows"* || "${out}" != *"and exit 1 with the violation line"* ]]; then
        printf 'self-test FAILED: -h output lacks the --self-test paragraph\n' >&2
        status=1
    else
        printf 'self-test ok: -h shows the --self-test paragraph\n'
    fi

    got=0
    out="$("$0" --bogus 2>&1)" || got=$?
    if [[ "${got}" -ne 2 || "${out}" != *"unknown option: --bogus"* ]]; then
        printf 'self-test FAILED: unknown option: exit %s, want 2\n%s\n' "${got}" "${out}" >&2
        status=1
    else
        printf 'self-test ok: unknown option exits 2\n'
    fi

    root="${WORK}/green-default"
    write_workflow "${root}" ci.yml <<'YAML'
name: A
on: push
defaults:
  run:
    shell: bash
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - run: echo hi
YAML
    expect_status "run step with the default passes" 0 "${root}" || status=1

    root="${WORK}/green-next-line"
    write_workflow "${root}" ci.yml <<'YAML'
name: A
on: push
defaults:
  run:
    shell: bash
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - name: x
        run:
          echo hi
YAML
    expect_status "run: with the value on the next line and the default passes" 0 "${root}" || status=1

    root="${WORK}/green-job-defaults"
    write_workflow "${root}" ci.yml <<'YAML'
name: A
on: push
jobs:
  a:
    runs-on: ubuntu-latest
    defaults:
      run:
        shell: bash
    steps:
      - uses: actions/checkout@v7
YAML
    expect_status "job-level defaults run: with only uses steps passes" 0 "${root}" || status=1

    root="${WORK}/green-uses"
    write_workflow "${root}" ci.yml <<'YAML'
name: A
on: push
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
YAML
    expect_status "uses-only workflow passes" 0 "${root}" || status=1

    root="${WORK}/green-yaml"
    write_workflow "${root}" ci.yaml <<'YAML'
name: A
on: push
defaults:
  run:
    shell: bash
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - run: echo hi
YAML
    expect_status ".yaml extension with the default passes" 0 "${root}" || status=1

    root="${WORK}/green-dq"
    write_workflow "${root}" ci.yml <<'YAML'
name: A
on: push
defaults:
  run:
    shell: "bash"
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - run: echo hi
YAML
    expect_status 'shell: "bash" passes' 0 "${root}" || status=1

    root="${WORK}/green-sq"
    write_workflow "${root}" ci.yml <<'YAML'
name: A
on: push
defaults:
  run:
    shell: 'bash'
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - run: echo hi
YAML
    expect_status "shell: 'bash' passes" 0 "${root}" || status=1

    root="${WORK}/green-block"
    write_workflow "${root}" ci.yml <<'YAML'
name: A
on: push
defaults:
  run:
    shell: bash
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - name: x
        run: |
          echo hi
YAML
    expect_status "run: | block scalar step with the default passes" 0 "${root}" || status=1

    root="${WORK}/green-comment"
    write_workflow "${root}" ci.yml <<'YAML'
name: A
on: push
defaults:
  # the shell for every step

  run:
    # bash, not sh

    shell: bash
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - run: echo hi
YAML
    expect_status "defaults block with a comment and a blank line passes" 0 "${root}" || status=1

    root="${WORK}/red-none"
    write_workflow "${root}" ci.yml <<'YAML'
name: A
on: push
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - run: echo hi
YAML
    expect_red "run step without the default fails" "${root}" ci.yml || status=1

    root="${WORK}/red-yaml"
    write_workflow "${root}" ci.yaml <<'YAML'
name: A
on: push
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - run: echo hi
YAML
    expect_red ".yaml extension without the default fails" "${root}" ci.yaml || status=1

    root="${WORK}/red-job"
    write_workflow "${root}" ci.yml <<'YAML'
name: A
on: push
jobs:
  a:
    runs-on: ubuntu-latest
    defaults:
      run:
        shell: bash
    steps:
      - run: echo hi
YAML
    expect_red "job-level default only fails" "${root}" ci.yml || status=1

    root="${WORK}/red-sh"
    write_workflow "${root}" ci.yml <<'YAML'
name: A
on: push
defaults:
  run:
    shell: sh
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - name: x
        run: |
          echo hi
YAML
    expect_red "default with another shell fails" "${root}" ci.yml || status=1

    root="${WORK}/red-scalar"
    write_workflow "${root}" ci.yml <<'YAML'
name: A
on: push
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - name: x
        uses: ./action
        with:
          script: |
            run: echo hi
YAML
    expect_red "run: text inside another key's block scalar counts as a step and fails (false failure)" "${root}" ci.yml || status=1

    root="${WORK}/red-input"
    write_workflow "${root}" ci.yml <<'YAML'
name: A
on: push
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - uses: ./action
        with:
          run: fast
YAML
    expect_red "an input named run counts as a step and fails (false failure)" "${root}" ci.yml || status=1

    root="${WORK}/red-next-line"
    write_workflow "${root}" ci.yml <<'YAML'
name: A
on: push
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - name: x
        run:
          echo hi
YAML
    expect_red "run: with the value on the next line and no default fails" "${root}" ci.yml || status=1

    root="${WORK}/red-quoted"
    write_workflow "${root}" ci.yml <<'YAML'
name: A
on: push
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - "run": echo hi
YAML
    expect_red 'quoted "run": key without the default fails' "${root}" ci.yml || status=1

    root="${WORK}/red-quoted-sq"
    write_workflow "${root}" ci.yml <<'YAML'
name: A
on: push
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - name: x
        'run': echo hi
YAML
    expect_red "quoted 'run': key without the default fails" "${root}" ci.yml || status=1

    root="${WORK}/red-space"
    write_workflow "${root}" "my flow.yml" <<'YAML'
name: A
on: push
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - run: echo hi
YAML
    expect_red "file name with a space fails" "${root}" "my flow.yml" || status=1

    root="${WORK}/missing"
    mkdir -p "${root}"
    expect_status "no workflows directory exits 2" 2 "${root}" "no workflows directory" || status=1

    root="${WORK}/empty"
    mkdir -p "${root}/.github/workflows"
    expect_status "empty workflows directory exits 2" 2 "${root}" "${root}/.github/workflows: no workflow files" || status=1
    return "${status}"
}

usage() {
    printf 'Usage: lint-workflows.sh [--self-test] [ROOT]\n' >&2
}

main() {
    local root
    case "${1:-}" in
        --self-test)
            self_test
            return
            ;;
        -h | --help)
            header
            return
            ;;
        -*)
            printf 'lint-workflows.sh: unknown option: %s\n' "$1" >&2
            usage
            return 2
            ;;
    esac
    root="${1:-$(cd "${SCRIPT_DIR}/.." && pwd)}"
    check "${root}"
}

main "$@"
