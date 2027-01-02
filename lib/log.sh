# shellcheck shell=sh
# Messages for the host scripts (install, update, uninstall, reset and
# firewall/).

die() {
    echo >&2
    echo "$@" >&2
    exit 1
}

info() {
    echo
    echo "$@"
}

warn() {
    echo >&2
    echo "$@" >&2
}

success() {
    echo
    echo "$@"
}
