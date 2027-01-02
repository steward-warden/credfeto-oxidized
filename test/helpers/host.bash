# shellcheck shell=bash
# A throwaway oxidized host for the host script tests (test/*.bats), in
# BATS_TEST_TMPDIR: a bare origin, an upstream clone to commit to, and the
# host's checkout of it (CHECKOUT), holding the real install, update,
# uninstall, reset, lib/, systemd/, oxidized/ and firewall/ (configure, sync
# and their inputs). Every host path the scripts use is under
# OXIDIZED_UPDATE_ROOT, and the stubs in helpers/stubs (first on PATH) stand in
# for systemctl, docker, firewall-cmd, nft, ssh-keygen and the rest: each
# records its call in STUB_LOG and keeps its state in STUB_STATE. The scripts
# run as root (STUB_UID=0, see the id stub). In the checkout, firewall/egress
# is the oxidized-egress stub (helpers/oxidized-egress).

bats_require_minimum_version 1.5.0

REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"

# shellcheck disable=SC2034 # used by the tests that load this file
UNITS="oxidized-update.service oxidized-update.timer oxidized-egress-refresh.service oxidized-egress-refresh.timer oxidized-firewall-sync.service oxidized-firewall-sync.timer"
# shellcheck disable=SC2034 # used by the tests that load this file
TIMERS="oxidized-update.timer oxidized-egress-refresh.timer oxidized-firewall-sync.timer"

# shellcheck disable=SC2034 # used by the tests that load this file
setup_host() {
    # A commit hook runs the suite with git's variables for the repo under
    # test set; the sandbox's git must not see them.
    unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_PREFIX
    unset OXIDIZED_UPDATE_LOCKED OXIDIZED_UPDATE_PULLED OXIDIZED_UPDATE_FULL OXIDIZED_UPDATE_INSTALLED_HEAD
    unset OXIDIZED_UPDATE_TRIGGER STUB_DOCKER_FAIL
    # The scripts run as root, as the timers run them.
    export STUB_UID=0
    export GIT_CONFIG_GLOBAL=/dev/null
    export GIT_CONFIG_NOSYSTEM=1
    export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.invalid
    export GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.invalid

    export OXIDIZED_UPDATE_ROOT="${BATS_TEST_TMPDIR}/root"
    export STUB_BIN="${BATS_TEST_DIRNAME}/helpers/stubs"
    export STUB_STATE="${BATS_TEST_TMPDIR}/stub"
    export STUB_LOG="${STUB_STATE}/calls"
    export PATH="${STUB_BIN}:${PATH}"

    ORIGIN="${BATS_TEST_TMPDIR}/origin.git"
    UPSTREAM="${BATS_TEST_TMPDIR}/upstream"
    CHECKOUT="${BATS_TEST_TMPDIR}/credfeto-oxidized"
    SYSTEMD_DIR="${OXIDIZED_UPDATE_ROOT}/etc/systemd/system"
    UPDATE_LINK="${OXIDIZED_UPDATE_ROOT}/usr/local/sbin/oxidized-update"
    SYNC_LINK="${OXIDIZED_UPDATE_ROOT}/usr/local/sbin/oxidized-firewall-sync"
    EGRESS_BIN="${OXIDIZED_UPDATE_ROOT}/usr/local/bin/oxidized-egress"
    LEGACY_EGRESS_REFRESH_BIN="${OXIDIZED_UPDATE_ROOT}/usr/local/bin/oxidized-refresh-egress-ipsets"
    LOCK_FILE="${OXIDIZED_UPDATE_ROOT}/run/oxidized-update.lock"
    STATE_DIR="${OXIDIZED_UPDATE_ROOT}/var/lib/credfeto-oxidized-host"
    LEGACY_STATE_DIR="${OXIDIZED_UPDATE_ROOT}/var/lib/oxidized-update"
    SHARE_DIR="${OXIDIZED_UPDATE_ROOT}/usr/local/share/credfeto-oxidized"
    # The default DATA_DIR, which also holds the firewall's state.
    DATA_DIR="${OXIDIZED_UPDATE_ROOT}/var/lib/credfeto-oxidized"
    FIREWALL="${STUB_STATE}/firewall"

    mkdir -p "${OXIDIZED_UPDATE_ROOT}/run/lock" "${SYSTEMD_DIR}" "${OXIDIZED_UPDATE_ROOT}/usr/local/bin" \
        "${OXIDIZED_UPDATE_ROOT}/usr/local/sbin" "${OXIDIZED_UPDATE_ROOT}/usr/local/share" \
        "${OXIDIZED_UPDATE_ROOT}/var/lib" "${FIREWALL}/permanent" "${FIREWALL}/runtime"
    : > "${STUB_LOG}"
    : > "${FIREWALL}/running"

    make_upstream
    git clone --quiet "${ORIGIN}" "${CHECKOUT}"
    printf 'OXIDIZED_TAG=latest\nUPDATE_MINUTE=17\n' > "${CHECKOUT}/.env"
    # Where a person runs the scripts, so none can reach the repo under test.
    cd "${CHECKOUT}" || return 1
}

# The upstream repo: the host scripts of the repo under test (its working
# tree, so uncommitted changes are tested), its oxidized/ config and the
# oxidized-egress stub.
make_upstream() {
    mkdir -p "${UPSTREAM}/firewall"
    cp -R "${REPO_ROOT}/install" "${REPO_ROOT}/update" "${REPO_ROOT}/uninstall" "${REPO_ROOT}/reset" \
        "${REPO_ROOT}/docker-compose.yml" "${REPO_ROOT}/lib" "${REPO_ROOT}/systemd" "${REPO_ROOT}/oxidized" \
        "${UPSTREAM}/"
    cp "${REPO_ROOT}/firewall/configure" "${REPO_ROOT}/firewall/sync" \
        "${REPO_ROOT}/firewall/github-egress-ranges" "${REPO_ROOT}/firewall/cloudflare-egress-ranges" \
        "${UPSTREAM}/firewall/"
    cp "${BATS_TEST_DIRNAME}/helpers/oxidized-egress" "${UPSTREAM}/firewall/egress"
    printf '.env\n' > "${UPSTREAM}/.gitignore"

    git init --quiet --initial-branch=main "${UPSTREAM}"
    git -C "${UPSTREAM}" add .
    git -C "${UPSTREAM}" commit --quiet -m "first"
    git clone --quiet --bare "${UPSTREAM}" "${ORIGIN}"
    git -C "${UPSTREAM}" remote add origin "${ORIGIN}"
}

# Commits a change to $1 (appends a comment line, creating the file and its
# folder if missing) upstream and pushes it.
push_change() {
    mkdir -p "$(dirname "${UPSTREAM}/$1")"
    printf '# change %s\n' "${RANDOM}" >> "${UPSTREAM}/$1"
    git -C "${UPSTREAM}" add "$1"
    git -C "${UPSTREAM}" commit --quiet -m "change $1"
    git -C "${UPSTREAM}" push --quiet origin main
}

checkout_head() {
    git -C "${CHECKOUT}" rev-parse HEAD
}

upstream_head() {
    git -C "${UPSTREAM}" rev-parse HEAD
}

# Runs ./update as oxidized-update.timer does: oxidized-update.service runs the
# link as root under the lock, with OXIDIZED_UPDATE_LOCKED=1.
run_timer_update() {
    run env OXIDIZED_UPDATE_LOCKED=1 flock -w 120 -E 75 "${LOCK_FILE}" "${UPDATE_LINK}"
}

# Runs firewall/sync as oxidized-firewall-sync.timer does: the link, as root.
run_timer_sync() {
    run "${SYNC_LINK}"
}

# Starts the call log again.
clear_calls() {
    : > "${STUB_LOG}"
}

# Fails, printing them, if any recorded calls match the extended regex $1.
refute_calls() {
    if grep -E -- "$1" "${STUB_LOG}"; then
        echo "unexpected calls matching: $1" >&2
        return 1
    fi
}

# Fails unless a recorded call matches the extended regex $1.
assert_call() {
    grep -qE -- "$1" "${STUB_LOG}" || {
        echo "no call matching: $1" >&2
        cat "${STUB_LOG}" >&2
        return 1
    }
}

# The line number of the first call matching the extended regex $1.
call_line() {
    grep -nE -- "$1" "${STUB_LOG}" | head -n 1 | cut -d: -f1
}

# Fails unless the file $2 holds exactly $1.
assert_file_is() {
    [ -f "$2" ] || {
        echo "missing: $2" >&2
        return 1
    }
    [ "$(cat "$2")" = "$1" ] || {
        echo "$2 holds '$(cat "$2")', expected '$1'" >&2
        return 1
    }
}

# Sets up the host the way ./install does on a fresh host.
fresh_install() {
    run "${CHECKOUT}/install"
    [ "${status}" -eq 0 ] || {
        printf '%s\n' "${output}" >&2
        return 1
    }
}

# Prints everything about the host the scripts can change: each path under
# OXIDIZED_UPDATE_ROOT (type, link target, content hash), the enabled and active
# units, the firewall config, the egress table and whether the stack is up.
host_state() {
    (
        cd "${OXIDIZED_UPDATE_ROOT}" || exit 1
        find . -print | LC_ALL=C sort | while IFS= read -r path; do
            if [ -L "${path}" ]; then
                printf '%s -> %s\n' "${path}" "$(readlink "${path}")"
            elif [ -f "${path}" ]; then
                printf '%s %s\n' "${path}" "$(sha256sum < "${path}" | cut -d' ' -f1)"
            else
                printf '%s/\n' "${path}"
            fi
        done
    )
    (
        cd "${STUB_STATE}" || exit 1
        find systemd firewall -type f -print 2> /dev/null | LC_ALL=C sort | while IFS= read -r path; do
            printf '%s:\n' "${path}"
            cat "${path}"
        done
        ls nft-oxd_egress stack-up 2> /dev/null || true
    )
}
