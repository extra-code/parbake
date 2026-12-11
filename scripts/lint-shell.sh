#!/bin/bash
# SPDX-FileCopyrightText: 2026 Christian Semmelmann
# SPDX-License-Identifier: Apache-2.0
# Kind: TOOL
# bash-floor: 3.2

# Checks the file hygiene of the shell files that ShellCheck and shfmt do not cover.
#
# Usage: lint-shell.sh [--self-test] [ROOT]
#
# Checked per shell file, a tracked or untracked-unignored regular file that is not a symlink
# and is a shell file by the definition `shfmt -f` uses (the set Taskfile.yml hands to ShellCheck and shfmt):
# the extension .sh, .bash, .bats, .mksh or .zsh, or a shebang on line 1 naming sh, bash, dash, mksh or zsh
# as /bin/X or /usr/bin/X, or as the argument of /bin/env or /usr/bin/env. Other paths (/usr/local/bin/bash),
# `env -S`, ksh and the .ksh extension are not in that set.
#   - A file with a shebang carries `# Kind: TOOL|GATE|CI|LIB|INST|RC|EMIT` and `# bash-floor: 3.2`
#     in lines 2 to 8. Files under scripts/fixtures/ are exempt: they are stub programs.
#   - No CR byte, no UTF-8 BOM.
#   - A tracked file with a shebang has the committed mode 100755.
# Every violation prints `file: reason` and the exit status is 1. The exit status is 2 when ROOT
# is not a git work tree, and for an unknown option.
#
# --self-test builds a clean repository in a temporary directory, expects exit 0 on it
# and exit 1 with the right message after planting each violation in a copy.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

KIND_PATTERN='^# Kind: (TOOL|GATE|CI|LIB|INST|RC|EMIT)$'
FLOOR_PATTERN='^# bash-floor: 3\.2$'
SHEBANG_PATTERN='^#![[:space:]]*(/usr)?/bin/(env[[:space:]]+)?(sh|bash|dash|mksh|zsh)([[:space:]]|$)'
EXEMPT_PREFIX="scripts/fixtures/"
BOM=$'\xef\xbb\xbf'

# header: prints the leading comment block from its first text line, without the `# `.
header() {
    awk 'NR >= 7 { if ($0 !~ /^#/) exit; sub(/^# ?/, ""); print }' "$0"
}

# check ROOT: prints violations, returns 1 when there are any.
check() {
    local root="$1" failed=0 file path first mode entry
    if ! git -C "${root}" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        printf '%s: not a git work tree\n' "${root}" >&2
        return 2
    fi

    while IFS= read -r -d '' file; do
        path="${root}/${file}"
        if [[ ! -f "${path}" || -L "${path}" ]]; then
            continue
        fi
        first=""
        IFS= read -r first <"${path}" || true
        first="${first#"${BOM}"}"
        case "${file}" in
            *.sh | *.bash | *.bats | *.mksh | *.zsh) ;;
            *)
                [[ "${first}" =~ ${SHEBANG_PATTERN} ]] || continue
                ;;
        esac

        if [[ "${first}" == '#!'* ]]; then
            if [[ "${file}" != "${EXEMPT_PREFIX}"* ]]; then
                if ! sed -n '2,8p' "${path}" | grep -Eq -e "${KIND_PATTERN}"; then
                    printf '%s: missing header "# Kind: TOOL|GATE|CI|LIB|INST|RC|EMIT" in lines 2 to 8\n' "${file}"
                    failed=1
                fi
                if ! sed -n '2,8p' "${path}" | grep -Eq -e "${FLOOR_PATTERN}"; then
                    printf '%s: missing header "# bash-floor: 3.2" in lines 2 to 8\n' "${file}"
                    failed=1
                fi
            fi
            entry="$(git -C "${root}" --literal-pathspecs ls-files -s -- "${file}")"
            mode="${entry%% *}"
            if [[ -n "${entry}" && "${mode}" == "100644" ]]; then
                printf '%s: committed mode is 100644 but the file has a shebang (git update-index --chmod=+x)\n' "${file}"
                failed=1
            fi
        fi
        if [[ -n "$(LC_ALL=C tr -dc '\r' <"${path}" | head -c 1)" ]]; then
            printf '%s: contains a CR byte\n' "${file}"
            failed=1
        fi
        if [[ "$(head -c 3 "${path}" | od -An -tx1 | tr -d ' \n')" == "efbbbf" ]]; then
            printf '%s: starts with a UTF-8 BOM\n' "${file}"
            failed=1
        fi
    done < <(git -C "${root}" ls-files -z -co --exclude-standard)
    return "${failed}"
}

# Writes a conforming repository below $1.
write_clean_tree() {
    local root="$1" header
    header="$(printf '#!/bin/bash\n# SPDX-FileCopyrightText: x\n# SPDX-License-Identifier: Apache-2.0\n# Kind: TOOL\n# bash-floor: 3.2\n')"
    mkdir -p "${root}/scripts/fixtures/dev-env" "${root}/lib"
    git -C "${root}" init -q
    git -C "${root}" config core.fileMode true
    printf '%s\n\ntrue\n' "${header}" >"${root}/scripts/tool.sh"
    printf '%s\n\ntrue\n' "${header}" >"${root}/scripts/extensionless"
    printf '%s\n\ntrue\n' "${header}" >"${root}/scripts/with space.sh"
    printf '#!/bin/bash\ntrue\n' >"${root}/scripts/fixtures/dev-env/stub"
    printf '# shellcheck shell=bash\ntrue\n' >"${root}/lib/lib.sh"
    printf '#!/usr/bin/python3\nprint(1)\n' >"${root}/scripts/py"
    printf 'plain text\r\n' >"${root}/notes.txt"
    chmod 755 "${root}/scripts/tool.sh" "${root}/scripts/extensionless" "${root}/scripts/with space.sh" \
        "${root}/scripts/fixtures/dev-env/stub" "${root}/scripts/py"
    chmod 644 "${root}/lib/lib.sh"
    git -C "${root}" add -A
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

self_test() {
    local base copy status=0 hdr base_header got out
    base_header='#!/bin/bash\n# SPDX-FileCopyrightText: x\n# SPDX-License-Identifier: Apache-2.0\n# Kind: TOOL\n# bash-floor: 3.2'
    base_header="$(printf '%b' "${base_header}")"
    WORK="$(mktemp -d)"
    trap 'rm -rf "${WORK}"' EXIT
    base="${WORK}/base"
    mkdir -p "${base}"
    write_clean_tree "${base}"
    expect_status "clean tree passes" 0 "${base}" || status=1

    # plant_want WANT DESCRIPTION FILE MODE MESSAGE CONTENT: writes printf-%b CONTENT to FILE and stages it.
    plant_want() {
        copy="${WORK}/case"
        rm -rf "${copy}"
        cp -R "${base}" "${copy}"
        mkdir -p "${copy}/$(dirname "$3")"
        printf '%b' "$6" >"${copy}/$3"
        chmod "$4" "${copy}/$3"
        git -C "${copy}" add -A
        expect_status "$2" "$1" "${copy}" "$5" || status=1
    }
    plant() { plant_want 1 "$@"; }

    hdr='#!/bin/bash\n# SPDX-FileCopyrightText: x\n# SPDX-License-Identifier: Apache-2.0\n'
    plant "missing Kind" scripts/new.sh 755 'new.sh: missing header "# Kind' "${hdr}# bash-floor: 3.2\ntrue\n"
    plant "missing bash-floor" scripts/new.sh 755 'new.sh: missing header "# bash-floor' "${hdr}# Kind: TOOL\ntrue\n"
    plant "unknown Kind" scripts/new.sh 755 'new.sh: missing header "# Kind' "${hdr}# Kind: BOGUS\n# bash-floor: 3.2\n"
    plant "wrong bash-floor" scripts/new.sh 755 'new.sh: missing header "# bash-floor' "${hdr}# Kind: TOOL\n# bash-floor: 4.4\n"
    plant "headers only on line 9" scripts/new.sh 755 'new.sh: missing header "# Kind' \
        "${hdr}#\n#\n#\n#\n#\n# Kind: TOOL\n# bash-floor: 3.2\n"
    plant "extensionless without header" scripts/newtool 755 'newtool: missing header "# Kind' '#!/usr/bin/env bash\ntrue\n'
    plant "CR byte" scripts/new.sh 755 'new.sh: contains a CR byte' "${hdr}# Kind: TOOL\n# bash-floor: 3.2\ntrue\r\n"
    plant "BOM" scripts/new.sh 755 'new.sh: starts with a UTF-8 BOM' "\xef\xbb\xbf${hdr}# Kind: TOOL\n# bash-floor: 3.2\n"
    plant "extensionless BOM" scripts/newtool 755 'newtool: starts with a UTF-8 BOM' "\xef\xbb\xbf${hdr}# Kind: TOOL\n# bash-floor: 3.2\n"
    plant "mode 100644 with shebang" scripts/new.sh 644 'new.sh: committed mode is 100644' "${hdr}# Kind: TOOL\n# bash-floor: 3.2\n"
    plant "violation in a file name with a space" "scripts/my tool.sh" 755 'my tool.sh: missing header "# Kind' "${hdr}# bash-floor: 3.2\n"
    plant "CR byte in a fixture" scripts/fixtures/dev-env/stub 755 'stub: contains a CR byte' '#!/bin/bash\r\ntrue\n'
    plant "fixture mode 100644" scripts/fixtures/dev-env/stub 644 'stub: committed mode is 100644' '#!/bin/bash\ntrue\n'

    # The shell-file set is the one shfmt -f lists: the extensions and shebangs below are found, the others skipped.
    local ext interp n=0
    for ext in sh bash bats mksh zsh; do
        plant "extension .${ext}" "scripts/ext.${ext}" 644 "ext.${ext}: contains a CR byte" 'true\r\n'
    done
    for interp in /bin/sh /bin/bash /usr/bin/bash /bin/dash /bin/mksh /bin/zsh '/bin/env bash' '/usr/bin/env bash' '/usr/bin/env zsh' '/bin/bash -e'; do
        n=$((n + 1))
        plant "shebang ${interp}" "scripts/she${n}" 755 "she${n}: missing header \"# Kind" "#!${interp}\ntrue\n"
    done
    plant_want 0 "extension .ksh is not a shell file" scripts/skip.ksh 644 "" 'true\r\n' || status=1
    plant_want 0 "ksh shebang is not a shell file" scripts/skip1 755 "" '#!/bin/ksh\ntrue\r\n' || status=1
    plant_want 0 "env -S shebang is not a shell file" scripts/skip2 755 "" '#!/usr/bin/env -S bash\ntrue\r\n' || status=1
    plant_want 0 "/usr/local/bin/bash shebang is not a shell file" scripts/skip3 755 "" '#!/usr/local/bin/bash\ntrue\r\n' || status=1
    plant_want 0 "/opt/homebrew/bin/bash shebang is not a shell file" scripts/skip4 755 "" '#!/opt/homebrew/bin/bash\ntrue\r\n' || status=1
    plant_want 0 "env with a path argument is not a shell file" scripts/skip5 755 "" '#!/usr/bin/env /bin/bash\ntrue\r\n' || status=1
    plant_want 0 "shebang without a path is not a shell file" scripts/skip6 755 "" '#!bash\ntrue\r\n' || status=1
    plant "shebang with a space after #!" scripts/she20 755 'she20: missing header "# Kind' '#! /bin/bash\ntrue\n'
    plant "CR byte in a .sh file without a shebang" scripts/crlf.sh 644 'crlf.sh: contains a CR byte' 'true\r\n'

    # A symlink to a shell file with a violation is skipped.
    copy="${WORK}/case"
    rm -rf "${copy}"
    cp -R "${base}" "${copy}"
    printf 'data\r\n' >"${copy}/target.txt"
    ln -s ../target.txt "${copy}/scripts/link.sh"
    git -C "${copy}" add -A
    expect_status "symlink to a file with a CR byte is skipped" 0 "${copy}" || status=1

    # An untracked, unignored shell file is checked, except for the committed mode.
    copy="${WORK}/case"
    rm -rf "${copy}"
    cp -R "${base}" "${copy}"
    printf '%s\n\ntrue\r\n' "${base_header}" >"${copy}/scripts/untracked.sh"
    chmod 644 "${copy}/scripts/untracked.sh"
    expect_status "untracked file with a CR byte" 1 "${copy}" 'untracked.sh: contains a CR byte' || status=1
    printf '%s\n\ntrue\n' "${base_header}" >"${copy}/scripts/untracked.sh"
    expect_status "untracked file with a shebang and mode 100644 passes" 0 "${copy}" || status=1

    got=0
    out="$("$0" --bogus 2>&1)" || got=$?
    if [[ "${got}" -ne 2 || "${out}" != *"unknown option: --bogus"* ]]; then
        printf 'self-test FAILED: unknown option: exit %s, want 2\n%s\n' "${got}" "${out}" >&2
        status=1
    else
        printf 'self-test ok: unknown option exits 2\n'
    fi

    # A ROOT that is not a git work tree stops with exit 2.
    mkdir -p "${WORK}/plain"
    expect_status "root that is not a git work tree" 2 "${WORK}/plain" 'not a git work tree' || status=1
    return "${status}"
}

usage() {
    printf 'Usage: lint-shell.sh [--self-test] [ROOT]\n' >&2
}

main() {
    local root=""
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
            printf 'lint-shell.sh: unknown option: %s\n' "$1" >&2
            usage
            return 2
            ;;
    esac
    root="${1:-$(cd "${SCRIPT_DIR}/.." && pwd)}"
    check "${root}"
}

main "$@"
