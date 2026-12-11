#!/bin/bash
# SPDX-FileCopyrightText: 2026 Christian Semmelmann
# SPDX-License-Identifier: Apache-2.0
# Kind: TOOL
# bash-floor: 3.2

# Checks the published documentation pages against the docs-quality rule set.
#
# Usage: lint-docs.sh [--self-test] [ROOT]
#
# Pages: the tracked and untracked (not ignored) docs/**/*.md, README.md, CHANGELOG.md, CONTRIBUTING.md and
# packaging/describe/README.md under ROOT. Pages under .agents/ and .claude/ are outside the gate.
# Gating checks (a finding or a usage error fails the gate): doc_declaration.py, page_type.py,
# landing_check.py, links_raw.py. Each finding prints as the check prints it.
# Reported only: prose.py. The summary line gives the count and the exit status ignores it.
# A missing check script fails the gate and names the script's path.
#
# Exit status: 0 clean, 1 a gating finding or a failed check, 2 a usage error or a bad ROOT.
# --self-test builds small trees and checks the status and the message of each case.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
CHECKS_DIR="${CHECKS_DIR:-${SCRIPT_DIR}/../.claude/skills/docs-quality-reference/checks}"
PAGE_SPECS=('docs/*.md' README.md CHANGELOG.md CONTRIBUTING.md packaging/describe/README.md)

# check ROOT: prints findings and the prose summary, returns 1 on a gating finding or a failed check.
check() {
    local root="$1" failed=0 script out status page count
    local pages=() docs_pages=()
    if [[ ! -d "${root}" ]]; then
        printf '%s: not a directory\n' "${root}" >&2
        return 2
    fi
    for script in doc_declaration page_type landing_check links_raw prose; do
        if [[ ! -f "${CHECKS_DIR}/${script}.py" ]]; then
            printf '%s: check script is missing, run grim install\n' "${CHECKS_DIR}/${script}.py" >&2
            return 1
        fi
    done
    cd "${root}"
    while IFS= read -r -d '' page; do
        pages+=("${page}")
        [[ "${page}" == docs/* ]] && docs_pages+=("${page}")
    done < <(git ls-files -z --cached --others --exclude-standard -- "${PAGE_SPECS[@]}" | sort -zu)
    if [[ ${#pages[@]} -eq 0 ]]; then
        printf '%s: no published pages found\n' "${root}" >&2
        return 1
    fi

    for script in doc_declaration page_type landing_check links_raw; do
        status=0
        if [[ "${script}" == links_raw ]]; then
            # Scoped to docs/: links_raw reads an extensionless link such as LICENSE as LICENSE.md.
            [[ ${#docs_pages[@]} -eq 0 ]] && continue
            out="$(python3 "${CHECKS_DIR}/${script}.py" --root docs "${docs_pages[@]}" 2>&1)" || status=$?
        else
            out="$(python3 "${CHECKS_DIR}/${script}.py" "${pages[@]}" 2>&1)" || status=$?
        fi
        [[ -n "${out}" ]] && printf '%s\n' "${out}"
        if [[ "${status}" -ne 0 ]]; then
            printf 'lint-docs: %s failed (exit %s)\n' "${script}" "${status}" >&2
            failed=1
        fi
    done

    status=0
    out="$(python3 "${CHECKS_DIR}/prose.py" "${pages[@]}" 2>&1)" || status=$?
    if [[ "${status}" -gt 1 ]]; then
        [[ -n "${out}" ]] && printf '%s\n' "${out}"
        printf 'lint-docs: prose failed (exit %s)\n' "${status}" >&2
        failed=1
    else
        count=0
        if [[ -n "${out}" ]]; then
            status=0
            count="$(printf '%s\n' "${out}" | grep -c ': DOC-')" || status=$?
            if [[ "${status}" -gt 1 ]]; then
                printf 'lint-docs: counting prose findings failed (grep exit %s)\n' "${status}" >&2
                return 1
            fi
        fi
        printf 'lint-docs: %s pages, %s prose findings (reported, not gating)\n' "${#pages[@]}" "${count}"
    fi
    return "${failed}"
}

# expect_status DESCRIPTION WANT ROOT [PATTERN]: the exit status is WANT and the output matches PATTERN.
expect_status() {
    local description="$1" want="$2" root="$3" pattern="${4:-}" got=0 out
    out="$( (check "${root}") 2>&1)" || got=$?
    if [[ "${got}" -ne "${want}" ]]; then
        printf 'self-test FAILED: %s: exit %s, want %s\n' "${description}" "${got}" "${want}" >&2
        return 1
    fi
    if [[ -n "${pattern}" ]] && ! printf '%s\n' "${out}" | grep -Eq -- "${pattern}"; then
        printf 'self-test FAILED: %s: output does not match %s\n' "${description}" "${pattern}" >&2
        return 1
    fi
    printf 'self-test ok: %s\n' "${description}"
}

# write_page FILE [DECLARED]: a short plain page, with the declaration pair when DECLARED is set.
write_page() {
    mkdir -p "$(dirname "$1")"
    if [[ -n "${2:-}" ]]; then
        printf '<!-- doc_type: reference -->\n\n# Page\n\nThe tool reads one file.\n' >"$1"
    else
        printf '# Page\n\nThe tool reads one file.\n' >"$1"
    fi
}

# new_repo NAME: an empty git repository under WORK.
new_repo() {
    mkdir -p "${WORK}/$1"
    git -C "${WORK}/$1" init -q
}

# stage_all NAME: stages every file of the repository.
stage_all() {
    git -C "${WORK}/$1" add -A
}

self_test() {
    local status=0 saved_checks="${CHECKS_DIR}" out
    WORK="$(mktemp -d)"
    trap 'rm -rf "${WORK}"' EXIT

    new_repo green
    write_page "${WORK}/green/docs/page.md" declared
    stage_all green
    expect_status "declared page passes" 0 "${WORK}/green" || status=1

    new_repo red
    write_page "${WORK}/red/docs/page.md" declared
    write_page "${WORK}/red/docs/bare.md"
    stage_all red
    expect_status "page without a declaration fails" 1 "${WORK}/red" 'bare\.md.*DOC-' || status=1

    new_repo untracked
    write_page "${WORK}/untracked/docs/page.md" declared
    stage_all untracked
    write_page "${WORK}/untracked/docs/fresh.md"
    expect_status "untracked page without a declaration fails" 1 "${WORK}/untracked" 'fresh\.md' || status=1

    new_repo outside
    write_page "${WORK}/outside/docs/page.md" declared
    write_page "${WORK}/outside/.agents/bare.md"
    write_page "${WORK}/outside/.claude/bare.md"
    stage_all outside
    expect_status "pages under .agents and .claude are outside the gate" 0 "${WORK}/outside" || status=1

    new_repo link
    write_page "${WORK}/link/docs/page.md" declared
    printf '\nSee [the gone page](gone.md).\n' >>"${WORK}/link/docs/page.md"
    stage_all link
    expect_status "broken link in a docs page fails" 1 "${WORK}/link" 'gone' || status=1

    new_repo prose
    write_page "${WORK}/prose/docs/page.md" declared
    printf 'It is a very long sentence that keeps going on and on with many extra words so that it passes the cap of twenty-five words easily; yes.\n' >>"${WORK}/prose/docs/page.md"
    stage_all prose
    expect_status "prose findings alone pass" 0 "${WORK}/prose" || status=1
    out="$( (check "${WORK}/prose") 2>&1)" || true
    if ! printf '%s\n' "${out}" | grep -Eq ', [1-9][0-9]* prose findings'; then
        printf 'self-test FAILED: prose count is not above 0\n' >&2
        status=1
    fi

    expect_status "a bad ROOT is a usage error" 2 "${WORK}/absent" 'not a directory' || status=1

    mkdir -p "${WORK}/empty-checks"
    CHECKS_DIR="${WORK}/empty-checks"
    expect_status "a missing check script fails and names its path" 1 "${WORK}/green" "${WORK}/empty-checks/doc_declaration\\.py" || status=1

    mkdir -p "${WORK}/stub-checks"
    cp "${saved_checks}"/*.py "${WORK}/stub-checks/"
    printf 'import sys\nsys.exit(2)\n' >"${WORK}/stub-checks/page_type.py"
    CHECKS_DIR="${WORK}/stub-checks"
    expect_status "a check that exits 2 fails the gate" 1 "${WORK}/green" 'page_type failed \(exit 2\)' || status=1
    CHECKS_DIR="${saved_checks}"

    if "$0" --bogus >/dev/null 2>&1; then
        printf 'self-test FAILED: an unknown option is accepted\n' >&2
        status=1
    else
        [[ $? -eq 2 ]] || {
            printf 'self-test FAILED: an unknown option does not exit 2\n' >&2
            status=1
        }
        printf 'self-test ok: an unknown option exits 2\n'
    fi
    return "${status}"
}

main() {
    local root=""
    case "${1:-}" in
        --self-test)
            self_test
            return
            ;;
        -h | --help)
            sed -n '7,19p' "$0" | sed 's/^# \{0,1\}//'
            return
            ;;
        -*)
            printf 'lint-docs: unknown option %s\n' "$1" >&2
            sed -n '9p' "$0" | sed 's/^# \{0,1\}//' >&2
            return 2
            ;;
    esac
    root="${1:-$(cd "${SCRIPT_DIR}/.." && pwd)}"
    check "${root}"
}

main "$@"
