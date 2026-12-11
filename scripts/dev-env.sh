#!/bin/bash
# SPDX-FileCopyrightText: 2026 Christian Semmelmann
# SPDX-License-Identifier: Apache-2.0
# Kind: TOOL
# bash-floor: 3.2

# Runs a development build of apple/container with container-runtime-macos.
#
# The development build lives in its own checkout, its own application data root and its
# own log root. The installed container stays untouched: its binaries, data and containers
# remain as they are. Both builds register the same launchd service, so only one runs at a
# time: `up` stops the installed services and `down` starts them again.
set -euo pipefail

PLUGIN_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MANAGED_SRC="${PLUGIN_ROOT}/.build/dev-env/container"
CONTAINER_SRC="${CONTAINER_SRC:-${MANAGED_SRC}}"
DEV_APP_ROOT="${DEV_APP_ROOT:-${HOME}/.container-macos-dev}"
DEV_LOG_ROOT="${DEV_LOG_ROOT:-${DEV_APP_ROOT}/logs}"
INSTALLED="${INSTALLED_CONTAINER:-/usr/local/bin/container}"
DEV="${CONTAINER_SRC}/bin/container"
STATE_FILE="${DEV_APP_ROOT}/.installed-was-running"
APISERVER_LABEL="com.apple.container.apiserver"
# The only repository the managed clone may come from, as a pin location and as the clone's origin.
LOCATION_PATTERN='^https://github\.com/extra-code/container(\.git)?$'

usage() {
    cat <<EOF
Usage: $(basename "$0") <command> [arguments]

Commands:
  build                 Build container and the plugin into ${CONTAINER_SRC}
  up [--no-build] [-y]  Stop the installed services and start the development services
  down                  Stop the development services and restart the installed ones
  status                Show which container services run
  run BUNDLE [ARGS...]  Run a macOS container from BUNDLE; ARGS go to 'container run'
  logs                  Follow the runtime plugin logs
  container ARGS...     Run the development CLI
  --self-test           Run the script's own checks against stub programs

Environment:
  CONTAINER_SRC          apple/container checkout (default: .build/dev-env/container, a clone of
                         the container revision in Package.resolved that build creates)
  DEV_APP_ROOT           Application data of the development build (default: ~/.container-macos-dev)
  INSTALLED_CONTAINER    Installed CLI (default: /usr/local/bin/container)
  CODESIGN_IDENTITY      Signing identity for the plugin build (default: - for ad hoc; keep it
                         with an ad-hoc container build; see docs/signing.md)
  PARBAKE_CODESIGN_IDENTITY
                         Signing identity for parbake alone (default: CODESIGN_IDENTITY)
EOF
}

step() { printf '==> %s\n' "$*"; }
fail() {
    echo "error: $*" >&2
    exit 1
}

# Prints the apiserver binary that launchd runs, or nothing when none runs. Returns 0 either way:
# launchctl exits non-zero for an unloaded service, and the awk reads all of the captured text so
# no writer is cut off by an early exit.
running_apiserver() {
    local text
    text="$(launchctl print "gui/$(id -u)/${APISERVER_LABEL}" 2>/dev/null)" || : # any launchctl status is tolerated
    awk '/^[[:space:]]*program = / && !seen { print $3; seen = 1 }' <<<"${text}"
}

dev_running() { [[ "$(running_apiserver)" == "${CONTAINER_SRC}/bin/container-apiserver" ]]; }

# Prints a field (location or revision) of the container pin in Package.resolved.
container_pin() {
    awk -v field="\"$1\"" '
        $1 == "\"identity\"" { pin = ($3 == "\"container\",") }
        pin && $1 == field { gsub(/[",]/, "", $3); print $3; exit }
    ' "${PLUGIN_ROOT}/Package.resolved"
}

# Clones the pinned container package into MANAGED_SRC and checks out its pinned revision.
# A CONTAINER_SRC override is used as it is.
sync_source() {
    [[ "${CONTAINER_SRC}" == "${MANAGED_SRC}" ]] || return 0
    local location revision origin
    location="$(container_pin location)"
    revision="$(container_pin revision)"
    [[ -n "${location}" && -n "${revision}" ]] || fail "Package.resolved pins no container package; run 'swift package resolve'"
    # The values reach git as arguments: only the one repository and a full lowercase hash pass.
    [[ "${location}" =~ ${LOCATION_PATTERN} ]] ||
        fail "the container location in Package.resolved is not https://github.com/extra-code/container; run 'swift package resolve'"
    [[ ${#revision} -eq 40 && "${revision}" != *[!0123456789abcdef]* ]] ||
        fail "the container revision in Package.resolved is not 40 lowercase hexadecimal characters; run 'swift package resolve'"
    if [[ ! -d "${MANAGED_SRC}/.git" ]]; then
        step "Cloning ${location} into ${MANAGED_SRC}"
        mkdir -p "$(dirname "${MANAGED_SRC}")"
        git clone -q --no-checkout -- "${location}" "${MANAGED_SRC}"
    fi
    # An existing clone keeps whatever origin it was given; fetch and checkout act on that one.
    origin="$(git -C "${MANAGED_SRC}" remote get-url origin 2>/dev/null)" || origin=""
    [[ "${origin}" =~ ${LOCATION_PATTERN} ]] ||
        fail "the origin of the clone ${MANAGED_SRC} is not https://github.com/extra-code/container; remove ${MANAGED_SRC} and run again"
    [[ "$(git -C "${MANAGED_SRC}" rev-parse HEAD 2>/dev/null)" == "${revision}" ]] && return 0
    step "Checking out container ${revision}"
    git -C "${MANAGED_SRC}" cat-file -e "${revision}^{commit}" 2>/dev/null || git -C "${MANAGED_SRC}" fetch -q origin "${revision}"
    git -C "${MANAGED_SRC}" -c advice.detachedHead=false checkout -q --detach "${revision}"
}

build() {
    sync_source
    step "Building container in ${CONTAINER_SRC}"
    make -C "${CONTAINER_SRC}" container
    step "Installing the plugin into ${CONTAINER_SRC}/libexec/container-plugins"
    ocx --project "${PLUGIN_ROOT}" exec -- task -d "${PLUGIN_ROOT}" install INSTALL_ROOT="${CONTAINER_SRC}" CODESIGN_IDENTITY="${CODESIGN_IDENTITY:--}" PARBAKE_CODESIGN_IDENTITY="${PARBAKE_CODESIGN_IDENTITY:-${CODESIGN_IDENTITY:--}}"
}

up() {
    local do_build=1 assume_yes=0
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --no-build)
                do_build=0
                shift
                ;;
            -y | --yes)
                assume_yes=1
                shift
                ;;
            *) fail "unknown option: $1" ;;
        esac
    done

    dev_running && fail "the development services already run"
    [[ "${do_build}" == 1 ]] && build
    [[ -x "${DEV}" ]] || fail "${DEV} not found; run '$(basename "$0") build'"

    mkdir -p "${DEV_APP_ROOT}" "${DEV_LOG_ROOT}"

    if [[ -n "$(running_apiserver)" ]]; then
        local running
        running="$("${INSTALLED}" list --quiet 2>/dev/null | wc -l | tr -d ' ')"
        if [[ "${running}" != 0 && "${assume_yes}" != 1 ]]; then
            read -r -p "Stopping the installed services stops ${running} running container(s). Continue? [y/N] " answer
            [[ "${answer}" == [yY] ]] || fail "aborted"
        fi
        # The file records that the installed services ran; it exists before the stop so an
        # interrupted or failed stop still lets 'down' start them again.
        [[ -e "${STATE_FILE}" ]] || touch "${STATE_FILE}"
        step "Stopping the installed container services"
        "${INSTALLED}" system stop
    fi

    step "Starting the development services (data: ${DEV_APP_ROOT})"
    "${DEV}" system start \
        --app-root "${DEV_APP_ROOT}" \
        --install-root "${CONTAINER_SRC}" \
        --log-root "${DEV_LOG_ROOT}" \
        --disable-kernel-install
    step "Development services run; '$(basename "$0") down' restores the installed ones"
}

down() {
    if dev_running; then
        step "Stopping the development services"
        "${DEV}" system stop
    fi
    if [[ -f "${STATE_FILE}" ]]; then
        step "Starting the installed container services"
        "${INSTALLED}" system start
        rm -f "${STATE_FILE}"
    fi
}

status() {
    local program
    program="$(running_apiserver)"
    if [[ -z "${program}" ]]; then
        echo "no container services run"
    elif dev_running; then
        echo "development services run (${program}, data: ${DEV_APP_ROOT})"
    else
        echo "installed services run (${program})"
    fi
}

run() {
    [[ $# -ge 1 ]] || fail "usage: $(basename "$0") run BUNDLE [ARGS...]"
    local bundle
    bundle="$(cd "$1" && pwd)"
    shift
    dev_running || fail "the development services do not run; start them with '$(basename "$0") up'"
    "${DEV}" run -d \
        --runtime container-runtime-macos \
        --label "runtime-macos.bundle=${bundle}" \
        --cpus 4 --memory 8G \
        "$@" \
        none
}

logs() {
    tail -F "${DEV_LOG_ROOT}"/container-runtime-macos-*.log
}

# --- self-test -------------------------------------------------------------------------------
#
# The self-test never touches the installed services. Before any case it moves every path the
# commands use into a temporary directory and puts stub launchctl, git and container programs
# first on PATH; it refuses to run a case unless that holds.

ST_DIR=""
ST_FIXTURES="${PLUGIN_ROOT}/scripts/fixtures/dev-env"
ST_STUBS="launchctl git container"

# Prints the fixture files that carry the container pin cases, one name per line.
st_pin_fixtures() {
    printf '%s\n' revision-upload-pack revision-short revision-uppercase location-other-host location-other-owner location-dash
}

# Creates the temporary directory, reassigns every path to it and installs the stubs.
st_setup() {
    local dir real stub
    dir="$(mktemp -d "${TMPDIR:-/tmp}/dev-env-self-test.XXXXXX")" || fail "mktemp failed"
    ST_DIR="${dir}"
    trap 'rm -rf "${ST_DIR:?}"' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    # A failed substitution would still assign an empty value, so the result lands in ST_DIR only on success.
    real="$(cd "${dir}" && pwd -P)" || fail "cannot resolve ${dir}"
    ST_DIR="${real}"

    PLUGIN_ROOT="${ST_DIR}/plugin"
    MANAGED_SRC="${PLUGIN_ROOT}/.build/dev-env/container"
    CONTAINER_SRC="${MANAGED_SRC}"
    DEV_APP_ROOT="${ST_DIR}/app"
    DEV_LOG_ROOT="${DEV_APP_ROOT}/logs"
    STUB_BIN="${ST_DIR}/bin"
    INSTALLED="${STUB_BIN}/container"
    DEV="${STUB_BIN}/container"
    STATE_FILE="${DEV_APP_ROOT}/.installed-was-running"
    STUB_LOG="${ST_DIR}/stub.log"
    mkdir -p "${PLUGIN_ROOT}" "${DEV_APP_ROOT}" "${STUB_BIN}"
    : >"${STUB_LOG}"
    export STUB_LOG
    for stub in ${ST_STUBS}; do
        cp "${ST_FIXTURES}/${stub}" "${STUB_BIN}/${stub}" 2>/dev/null || true
    done
    PATH="${STUB_BIN}:${PATH}"
}

# Exits 1 unless every stub is executable, resolves first on PATH and every path lies in ST_DIR.
st_guard() {
    local stub path
    [[ -n "${ST_DIR}" && -d "${ST_DIR}" ]] || fail "self-test: no temporary directory"
    for stub in ${ST_STUBS}; do
        [[ -f "${STUB_BIN}/${stub}" && -x "${STUB_BIN}/${stub}" ]] || fail "self-test: stub ${stub} is missing or not executable"
        [[ "$(command -v "${stub}")" == "${STUB_BIN}/${stub}" ]] || fail "self-test: ${stub} does not resolve to the stub"
    done
    for path in "${PLUGIN_ROOT}" "${MANAGED_SRC}" "${CONTAINER_SRC}" "${DEV_APP_ROOT}" "${DEV_LOG_ROOT}" "${INSTALLED}" "${DEV}" "${STATE_FILE}"; do
        case "${path}" in
            "${ST_DIR}"/*) ;;
            *) fail "self-test: ${path} lies outside ${ST_DIR}" ;;
        esac
    done
}

ST_FAILS=0
ST_RC=0

# Prints the passing line of a case, or counts and prints its failing line.
st_report() {
    if [[ "$2" == ok ]]; then
        printf 'self-test ok: %s\n' "$1"
    else
        ST_FAILS=$((ST_FAILS + 1))
        printf 'self-test FAILED: %s: %s\n' "$1" "$3"
    fi
}

# Starts a case from a clean state: no stub control variables, an empty log, no state file.
st_reset() {
    st_guard
    unset STUB_LAUNCHCTL_OUTPUT STUB_LAUNCHCTL_STATUS STUB_CONTAINER_LIST STUB_CONTAINER_STOP_STATUS STUB_GIT_STATUS STUB_GIT_ORIGIN STUB_GIT_CAT_FILE_STATUS
    : >"${STUB_LOG}"
    rm -f "${STATE_FILE}" "${ST_DIR}/out" "${ST_DIR}/err" "${ST_DIR}/launchctl.out" "${ST_DIR}/list.out"
}

# Runs a command in a subshell with standard input $1, leaving its status in ST_RC and its output in
# ST_DIR/out and ST_DIR/err. The subshell is a background job waited for, so errexit stays active in it.
st_run() {
    local input="$1"
    shift
    ST_RC=0
    ("$@") <<<"${input}" >"${ST_DIR}/out" 2>"${ST_DIR}/err" &
    wait "$!" || ST_RC=$?
}

# Makes the stub launchctl report a loaded installed apiserver, with $1 extra padding lines after it.
st_installed_loaded() {
    local padding="$1" i=0
    {
        printf '\tprogram = /usr/local/bin/container-apiserver\n'
        while ((i < padding)); do
            printf 'padding line %05d xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\n' "${i}"
            i=$((i + 1))
        done
    } >"${ST_DIR}/launchctl.out"
    export STUB_LAUNCHCTL_OUTPUT="${ST_DIR}/launchctl.out"
}

# True when the stub log holds exactly the line $1.
st_logged() { grep -Fxq -- "$1" "${STUB_LOG}"; }

st_case_exit_113() {
    local name=running_apiserver_launchctl_exit_113 out
    st_reset
    export STUB_LAUNCHCTL_STATUS=113
    st_run "" running_apiserver
    out="$(<"${ST_DIR}/out")"
    if [[ "${ST_RC}" != 0 || -n "${out}" ]]; then
        st_report "${name}" fail "running_apiserver gave status ${ST_RC} and output '${out}'"
        return 0
    fi
    st_run "" status
    out="$(<"${ST_DIR}/out")"
    if [[ "${ST_RC}" != 0 || "${out}" != "no container services run" ]]; then
        st_report "${name}" fail "status gave ${ST_RC} and '${out}'"
        return 0
    fi
    st_report "${name}" ok
}

st_case_large_output() {
    local name=running_apiserver_large_output out
    st_reset
    st_installed_loaded 2000
    st_run "" running_apiserver
    out="$(<"${ST_DIR}/out")"
    if [[ "${ST_RC}" != 0 || "${out}" != /usr/local/bin/container-apiserver ]]; then
        st_report "${name}" fail "running_apiserver gave status ${ST_RC} and output '${out}'"
        return 0
    fi
    st_run "" status
    out="$(<"${ST_DIR}/out")"
    if [[ "${ST_RC}" != 0 || "${out}" != "installed services run (/usr/local/bin/container-apiserver)" ]]; then
        st_report "${name}" fail "status gave ${ST_RC} and '${out}'"
        return 0
    fi
    st_report "${name}" ok
}

st_case_stop_failure() {
    local name=up_stop_failure_keeps_state_file
    st_reset
    st_installed_loaded 3
    export STUB_CONTAINER_STOP_STATUS=1
    st_run "" up --no-build -y
    if [[ "${ST_RC}" == 0 ]]; then
        st_report "${name}" fail "up succeeded although the stop failed"
        return 0
    fi
    if [[ ! -f "${STATE_FILE}" ]]; then
        st_report "${name}" fail "the state file is gone after the failed stop"
        return 0
    fi
    st_run "" down
    if [[ "${ST_RC}" != 0 ]] || ! st_logged "container system start" || [[ -e "${STATE_FILE}" ]]; then
        st_report "${name}" fail "down status ${ST_RC}, started installed services: $(st_logged 'container system start' && echo yes || echo no), file removed: $([[ -e "${STATE_FILE}" ]] && echo no || echo yes)"
        return 0
    fi
    st_report "${name}" ok
}

st_case_aborted_prompt() {
    local name=up_aborted_prompt_writes_nothing
    st_reset
    st_installed_loaded 3
    printf 'one\n' >"${ST_DIR}/list.out"
    export STUB_CONTAINER_LIST="${ST_DIR}/list.out"
    st_run "n" up --no-build
    if [[ "${ST_RC}" == 0 ]]; then
        st_report "${name}" fail "up succeeded although the prompt was answered no"
    elif [[ -e "${STATE_FILE}" ]]; then
        st_report "${name}" fail "an aborted prompt wrote the state file"
    elif st_logged "container system stop"; then
        st_report "${name}" fail "system stop ran after an aborted prompt"
    else
        st_report "${name}" ok
    fi
}

st_case_up_twice() {
    local name=up_twice_keeps_state_file
    st_reset
    : >"${STATE_FILE}"
    st_run "" up --no-build -y
    if [[ "${ST_RC}" != 0 ]]; then
        st_report "${name}" fail "up gave status ${ST_RC}"
    elif [[ ! -f "${STATE_FILE}" ]]; then
        st_report "${name}" fail "up deleted the state file left by an interrupted run"
    elif ! st_logged "container system start --app-root ${DEV_APP_ROOT} --install-root ${CONTAINER_SRC} --log-root ${DEV_LOG_ROOT} --disable-kernel-install"; then
        st_report "${name}" fail "up did not reach the start of the development services"
    else
        st_report "${name}" ok
    fi
}

st_case_up_after_interrupted_up() {
    local name=up_after_interrupted_up_keeps_state_file
    st_reset
    st_installed_loaded 3
    : >"${STATE_FILE}"
    st_run "" up --no-build -y
    if [[ "${ST_RC}" != 0 ]]; then
        st_report "${name}" fail "up gave status ${ST_RC}: $(<"${ST_DIR}/err")"
        return 0
    elif [[ ! -f "${STATE_FILE}" ]]; then
        st_report "${name}" fail "up deleted the state file left by an interrupted run"
        return 0
    elif ! st_logged "container system stop"; then
        st_report "${name}" fail "up did not stop the installed services"
        return 0
    fi
    : >"${STUB_LOG}"
    st_run "" down
    if [[ "${ST_RC}" != 0 ]] || ! st_logged "container system start" || [[ -e "${STATE_FILE}" ]]; then
        st_report "${name}" fail "down status ${ST_RC}, started installed services: $(st_logged 'container system start' && echo yes || echo no), file removed: $([[ -e "${STATE_FILE}" ]] && echo no || echo yes)"
        return 0
    fi
    st_report "${name}" ok
}

# Each probe runs in a subshell of st_run, so its changes never reach the next case. It calls only
# st_guard, which uses builtins and fail; the line after the call must never run.
st_probe_missing_stub() {
    local partial="${ST_DIR}/bin-partial" stub
    mkdir -p "${partial}"
    for stub in launchctl container; do
        cp "${STUB_BIN}/${stub}" "${partial}/${stub}"
    done
    STUB_BIN="${partial}"
    PATH="${partial}:${PATH}"
    st_guard
    echo reached
}

st_probe_outside_path() {
    DEV_LOG_ROOT="/var/empty/dev-env-outside"
    st_guard
    echo reached
}

st_case_guard_refuses() {
    local name=guard_refuses_missing_stub_and_outside_path out err
    st_reset
    st_run "" st_probe_missing_stub
    out="$(<"${ST_DIR}/out")"
    err="$(<"${ST_DIR}/err")"
    if [[ "${ST_RC}" == 0 ]]; then
        st_report "${name}" fail "st_guard passed with a stub missing"
        return 0
    elif [[ "${err}" != *"self-test: stub git is missing or not executable"* ]]; then
        st_report "${name}" fail "the missing-stub message is wrong: ${err}"
        return 0
    elif [[ -n "${out}" ]]; then
        st_report "${name}" fail "code ran after the guard refused: ${out}"
        return 0
    fi
    st_run "" st_probe_outside_path
    out="$(<"${ST_DIR}/out")"
    err="$(<"${ST_DIR}/err")"
    if [[ "${ST_RC}" == 0 ]]; then
        st_report "${name}" fail "st_guard passed with a path outside the temporary directory"
    elif [[ "${err}" != *"/var/empty/dev-env-outside lies outside ${ST_DIR}"* ]]; then
        st_report "${name}" fail "the outside-path message is wrong: ${err}"
    elif [[ -n "${out}" ]]; then
        st_report "${name}" fail "code ran after the guard refused: ${out}"
    elif [[ -s "${STUB_LOG}" ]]; then
        st_report "${name}" fail "a program ran: $(<"${STUB_LOG}")"
    else
        st_report "${name}" ok
    fi
}

# Places the fixture $1 as Package.resolved under PLUGIN_ROOT and removes any earlier clone.
st_place_pin() {
    rm -rf "${MANAGED_SRC}"
    cp "${ST_FIXTURES}/Package.resolved.$1" "${PLUGIN_ROOT}/Package.resolved"
}

st_case_pin_refused() {
    local fixture="$1" field name err
    name="pin_refused_${fixture}"
    case "${fixture}" in
        location-*) field=location ;;
        *) field=revision ;;
    esac
    st_reset
    st_place_pin "${fixture}"
    st_run "" sync_source
    err="$(<"${ST_DIR}/err")"
    if [[ "${ST_RC}" == 0 ]]; then
        st_report "${name}" fail "sync_source accepted the fixture"
    elif [[ "${ST_RC}" != 1 ]]; then
        st_report "${name}" fail "sync_source exited ${ST_RC}, not 1"
    elif [[ "${err}" != *"container ${field} in Package.resolved"* ]]; then
        st_report "${name}" fail "the message does not name ${field}: ${err}"
    elif [[ "${err}" != *"swift package resolve"* ]]; then
        st_report "${name}" fail "the message does not point at swift package resolve: ${err}"
    elif [[ -s "${STUB_LOG}" ]]; then
        st_report "${name}" fail "git ran: $(<"${STUB_LOG}")"
    else
        st_report "${name}" ok
    fi
}

st_case_pin_valid() {
    local name=pin_valid_clones_with_separator
    st_reset
    st_place_pin valid
    st_run "" sync_source
    if [[ "${ST_RC}" != 0 ]]; then
        st_report "${name}" fail "sync_source gave status ${ST_RC}: $(<"${ST_DIR}/err")"
    elif ! st_logged "git clone -q --no-checkout -- https://github.com/extra-code/container.git ${MANAGED_SRC}"; then
        st_report "${name}" fail "the clone invocation lacks -- before the location: $(<"${STUB_LOG}")"
    elif ! st_logged "git -C ${MANAGED_SRC} -c advice.detachedHead=false checkout -q --detach c1e229c92ed4629979d5a1315f2bbced147747fc"; then
        st_report "${name}" fail "the checkout did not run: $(<"${STUB_LOG}")"
    else
        st_report "${name}" ok
    fi
}

st_case_clone_failure() {
    local name=clone_failure_stops_sync_source
    st_reset
    st_place_pin valid
    export STUB_GIT_STATUS=1
    st_run "" sync_source
    if [[ "${ST_RC}" == 0 ]]; then
        st_report "${name}" fail "sync_source succeeded although the clone failed"
    elif ! st_logged "git clone -q --no-checkout -- https://github.com/extra-code/container.git ${MANAGED_SRC}"; then
        st_report "${name}" fail "the clone did not run: $(<"${STUB_LOG}")"
    elif grep -q ' checkout ' "${STUB_LOG}"; then
        st_report "${name}" fail "checkout ran after the failed clone"
    else
        st_report "${name}" ok
    fi
}

st_case_clone_foreign_origin() {
    local name=existing_clone_foreign_origin_refused err
    st_reset
    st_place_pin valid
    mkdir -p "${MANAGED_SRC}/.git"
    export STUB_GIT_ORIGIN=https://user:token@example.invalid/x.git
    export STUB_GIT_CAT_FILE_STATUS=1
    st_run "" sync_source
    err="$(<"${ST_DIR}/err")"
    if [[ "${ST_RC}" != 1 ]]; then
        st_report "${name}" fail "sync_source exited ${ST_RC}, not 1"
    elif [[ "${err}" != *"${MANAGED_SRC}"* || "${err}" != *"remove ${MANAGED_SRC}"* ]]; then
        st_report "${name}" fail "the message does not name the clone and say to remove it: ${err}"
    elif [[ "${err}" == *example.invalid* || "${err}" == *token* ]]; then
        st_report "${name}" fail "the message prints the foreign origin: ${err}"
    elif grep -Eq ' (fetch|checkout|rev-parse|cat-file) ' "${STUB_LOG}"; then
        st_report "${name}" fail "git acted on the clone: $(<"${STUB_LOG}")"
    else
        st_report "${name}" ok
    fi
}

st_case_clone_expected_origin() {
    local name=existing_clone_expected_origin_fetches
    st_reset
    st_place_pin valid
    mkdir -p "${MANAGED_SRC}/.git"
    export STUB_GIT_CAT_FILE_STATUS=1
    st_run "" sync_source
    if [[ "${ST_RC}" != 0 ]]; then
        st_report "${name}" fail "sync_source gave status ${ST_RC}: $(<"${ST_DIR}/err")"
    elif ! st_logged "git -C ${MANAGED_SRC} fetch -q origin c1e229c92ed4629979d5a1315f2bbced147747fc"; then
        st_report "${name}" fail "the fetch did not run: $(<"${STUB_LOG}")"
    elif ! st_logged "git -C ${MANAGED_SRC} -c advice.detachedHead=false checkout -q --detach c1e229c92ed4629979d5a1315f2bbced147747fc"; then
        st_report "${name}" fail "the checkout did not run: $(<"${STUB_LOG}")"
    elif st_logged "git clone -q --no-checkout -- https://github.com/extra-code/container.git ${MANAGED_SRC}"; then
        st_report "${name}" fail "an existing clone was cloned again"
    else
        st_report "${name}" ok
    fi
}

self_test() {
    local name
    st_setup
    st_guard
    st_case_exit_113
    st_case_large_output
    st_case_stop_failure
    st_case_aborted_prompt
    st_case_up_twice
    st_case_up_after_interrupted_up
    st_case_guard_refuses
    while IFS= read -r name; do
        st_case_pin_refused "${name}"
    done < <(st_pin_fixtures)
    st_case_pin_valid
    st_case_clone_failure
    st_case_clone_foreign_origin
    st_case_clone_expected_origin
    [[ "${ST_FAILS}" == 0 ]] || exit 1
}

if [[ "${1:-}" == "--self-test" ]]; then
    self_test
    exit 0
fi

command="${1:-}"
[[ -n "${command}" ]] || {
    usage
    exit 2
}
shift
case "${command}" in
    build) build ;;
    up) up "$@" ;;
    down) down ;;
    status) status ;;
    run) run "$@" ;;
    logs) logs ;;
    container)
        dev_running || fail "the development services do not run"
        "${DEV}" "$@"
        ;;
    -h | --help | help) usage ;;
    *)
        usage >&2
        exit 2
        ;;
esac
