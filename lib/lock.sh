# shellcheck shell=sh
# The update lock: every job that pulls the checkout or changes the host holds
# it (install, update, uninstall, oxidized-update.service and firewall/sync),
# so no two of them run at once. Needs log.sh.

# Keep in sync with systemd/oxidized-update.service.
UPDATE_LOCK_FILE="${OXIDIZED_UPDATE_ROOT:-}/run/oxidized-update.lock"

# Runs the script ($1, its arguments after it) again under the lock and exits
# with its status, unless this process already holds the lock
# (OXIDIZED_UPDATE_LOCKED=1, set by oxidized-update.service and by the run
# under the lock): then it returns at once, so ./update can run
# ./install --no-update and ./install can run ./update. A lock that is held
# stops the script with an error.
hold_update_lock() {
    [ "${OXIDIZED_UPDATE_LOCKED:-}" != "1" ] || return 0

    command -v flock >/dev/null 2>&1 || die "flock is required"

    lock_status=0
    OXIDIZED_UPDATE_LOCKED=1 flock -n -E 75 "${UPDATE_LOCK_FILE}" "$@" || lock_status=$?
    [ "${lock_status}" -ne 75 ] || die "Another update is already running (${UPDATE_LOCK_FILE} is locked)"
    exit "${lock_status}"
}
