# shellcheck shell=sh
# The systemd units and timers ./install sets up from systemd/ and ./uninstall
# removes, and the links they run. Needs log.sh and env.sh.

SYSTEMD_DIR="${OXIDIZED_UPDATE_ROOT:-}/etc/systemd/system"

# Every unit this repo installs, and the timers among them.
# shellcheck disable=SC2034 # used by the scripts that source this file
OXIDIZED_UNITS="oxidized-update.service oxidized-update.timer oxidized-egress-refresh.service oxidized-egress-refresh.timer oxidized-firewall-sync.service oxidized-firewall-sync.timer"
# shellcheck disable=SC2034 # used by the scripts that source this file
OXIDIZED_TIMERS="oxidized-update.timer oxidized-egress-refresh.timer oxidized-firewall-sync.timer"

# oxidized-update.service runs ./update through this link, and
# oxidized-firewall-sync.service runs firewall/sync through the other.
# shellcheck disable=SC2034 # used by the scripts that source this file
UPDATE_LINK="${OXIDIZED_UPDATE_ROOT:-}/usr/local/sbin/oxidized-update"
# shellcheck disable=SC2034 # used by the scripts that source this file
SYNC_LINK="${OXIDIZED_UPDATE_ROOT:-}/usr/local/sbin/oxidized-firewall-sync"

# On the hour, when .env sets neither UPDATE_MINUTE nor WATCHTOWER_SCHEDULE.
DEFAULT_UPDATE_MINUTE="00"

# Prints the minute (00-59) oxidized-update.timer fires at: UPDATE_MINUTE, else
# the minute field of the host's old WATCHTOWER_SCHEDULE (a 6-field cron with
# seconds, "0 17 * * * *", or a 5-field one, "17 * * * *"), so a host keeps its
# old slot without an .env edit; else DEFAULT_UPDATE_MINUTE.
update_minute() {
    minute="$(env_value UPDATE_MINUTE)"
    source_name="UPDATE_MINUTE"

    if [ -z "${minute}" ]; then
        schedule="$(env_value WATCHTOWER_SCHEDULE)"
        source_name="WATCHTOWER_SCHEDULE"

        # The fields hold '*', which must not glob.
        set -f
        # shellcheck disable=SC2086 # intentional word splitting into the cron fields
        set -- ${schedule}
        set +f

        case "$#" in
            6) minute="$2" ;;
            5) minute="$1" ;;
            0) minute="" ;;
            *) die "WATCHTOWER_SCHEDULE in ${ENV_FILE} is not a 5 or 6 field cron expression - set UPDATE_MINUTE" ;;
        esac
    fi

    if [ -z "${minute}" ]; then
        minute="${DEFAULT_UPDATE_MINUTE}"
        source_name="the default"
    fi

    case "${minute}" in
        [0-9]) minute="0${minute}" ;;
        [0-5][0-9]) ;;
        *) die "The update minute from ${source_name} is '${minute}', not a single minute 0-59 - set UPDATE_MINUTE in ${ENV_FILE}" ;;
    esac

    printf '%s\n' "${minute}"
}

# Writes systemd/$1 to $2 with @UPDATE_MINUTE@ replaced by the minute above
# ($3).
render_unit() {
    sed -e "s|@UPDATE_MINUTE@|$3|g" "${BASEDIR}/systemd/$1" > "$2" || die "Failed to render $1"
}

# Installs a unit file when it differs from the installed one. Prints its name
# when it changed.
install_unit() {
    source_file="$1"
    unit="$2"
    target="${SYSTEMD_DIR}/${unit}"

    if [ -f "${target}" ] && cmp -s "${source_file}" "${target}"; then
        return 0
    fi

    install -m 644 "${source_file}" "${target}" || die "Failed to install ${target}"
    printf '%s\n' "${unit}"
}
