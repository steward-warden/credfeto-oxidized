# shellcheck shell=sh
# State kept on the host between runs, and where the stack keeps its data.
# Needs log.sh and env.sh.

# OXIDIZED_UPDATE_ROOT, unset on a host, puts every host path the scripts use
# (in lib/ and firewall/) under another directory; only the tests under test/
# set it.

# The host scripts' own root-owned state. Not /var/lib/credfeto-oxidized: that
# is the default DATA_DIR, which ./install hands to the container's user and
# docker-compose.yml mounts into the container.
STATE_DIR="${OXIDIZED_UPDATE_ROOT:-}/var/lib/credfeto-oxidized-host"

# Where versions before the host script contract kept the same state.
# migrate_state_dir moves it here; until then read_state falls back to it.
LEGACY_STATE_DIR="${OXIDIZED_UPDATE_ROOT:-}/var/lib/oxidized-update"

# The commit the last successful ./update applied, written at the end of the
# run.
# shellcheck disable=SC2034 # used by the scripts that source this file
APPLIED_HEAD_FILE="${STATE_DIR}/update-applied-head"

# The firewall's state: what firewall/configure writes for firewall/egress and
# firewall/sync, and firewall/egress's own cache. Keep in sync with STATE_DIR
# in firewall/egress.
FIREWALL_STATE_DIR="${OXIDIZED_UPDATE_ROOT:-}/var/lib/credfeto-oxidized"
# shellcheck disable=SC2034 # used by the scripts that source this file
FIREWALL_APPLIED_HEAD_FILE="${FIREWALL_STATE_DIR}/firewall-applied-head"
# Every file in FIREWALL_STATE_DIR that is firewall state, not data.
# shellcheck disable=SC2034 # used by the scripts that source this file
FIREWALL_STATE_FILES="egress-enforce egress-devices egress-resolved.json egress.nft egress.lock firewall-applied-head"

# What ./install renders into the units and timers it installs: when a commit
# changes any of these, ./update runs ./install --no-update before it applies
# the commit.
# shellcheck disable=SC2034 # used by the scripts that source this file
INSTALL_PATHS="install lib/units.sh systemd"

# Prints the directory with the stack's data (DATA_DIR in .env; config,
# router.db, SSH keys and the local backup repo), kept by ./uninstall unless
# --purge.
data_dir() {
    dir="$(env_value DATA_DIR)"
    printf '%s%s\n' "${OXIDIZED_UPDATE_ROOT:-}" "${dir:-/var/lib/credfeto-oxidized}"
}

# Prints the state file $1 (a name in STATE_DIR), or the copy in
# LEGACY_STATE_DIR when it has not been moved yet; nothing when neither
# exists.
read_state() {
    cat "${STATE_DIR}/$1" 2> /dev/null || cat "${LEGACY_STATE_DIR}/$1" 2> /dev/null || true
}

# Moves everything in directory $1 into directory $2 (created if missing),
# then removes $1. An entry $2 already has is the current one, so the old
# copy is dropped rather than moved over it. Does nothing when $1 does not
# exist, so it is safe to run any number of times.
move_dir_contents() {
    [ -d "$1" ] || return 0
    install -d -m 755 "$2" || die "Failed to create $2"
    for _old in "$1"/* "$1"/.[!.]* "$1"/..?*; do
        [ -e "${_old}" ] || [ -L "${_old}" ] || continue
        _name="${_old##*/}"
        if [ -e "$2/${_name}" ] || [ -L "$2/${_name}" ]; then
            rm -rf "${_old}" || die "Failed to remove ${_old}"
        else
            mv "${_old}" "$2/${_name}" || die "Failed to move ${_old} to $2"
        fi
    done
    rmdir "$1" || die "Failed to remove $1"
}

# Moves the state from LEGACY_STATE_DIR into STATE_DIR (see move_dir_contents).
migrate_state_dir() {
    if [ -d "${LEGACY_STATE_DIR}" ]; then
        info "Moving the state in ${LEGACY_STATE_DIR} to ${STATE_DIR}"
    fi
    move_dir_contents "${LEGACY_STATE_DIR}" "${STATE_DIR}"
}
