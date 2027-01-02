# shellcheck shell=sh
# The host scripts run as root (the timers do; a person runs them as root
# too).

is_root() {
    [ "$(id -u)" -eq 0 ]
}
