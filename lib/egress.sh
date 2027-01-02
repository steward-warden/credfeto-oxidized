# shellcheck shell=sh
# The egress nftables table inet oxd_egress, built and loaded by
# firewall/egress (installed as /usr/local/bin/oxidized-egress, which
# oxidized-egress-refresh.timer runs). Needs log.sh, env.sh and state.sh.

# shellcheck disable=SC2034 # used by the scripts that source this file
EGRESS_BIN="${OXIDIZED_UPDATE_ROOT:-}/usr/local/bin/oxidized-egress"
# The published ranges firewall/egress reads. Keep in sync with RANGES_DIR in
# firewall/egress.
EGRESS_SHARE_DIR="${OXIDIZED_UPDATE_ROOT:-}/usr/local/share/credfeto-oxidized"
# What oxidized-egress replaced in older versions.
# shellcheck disable=SC2034 # used by the scripts that source this file
LEGACY_EGRESS_REFRESH_BIN="${OXIDIZED_UPDATE_ROOT:-}/usr/local/bin/oxidized-refresh-egress-ipsets"

# Installs oxidized-egress, the ranges it reads and the enforcement flag it
# reads from FIREWALL_STATE_DIR: "true" when OXIDIZED_FIREWALL_ENFORCE=true in
# .env, else "false" (observation mode).
install_egress() {
    egress_enforce="false"
    if [ "$(env_value OXIDIZED_FIREWALL_ENFORCE)" = "true" ]; then
        egress_enforce="true"
    fi
    install -d -m 755 "${EGRESS_SHARE_DIR}" "${FIREWALL_STATE_DIR}" ||
        die "Failed to create ${EGRESS_SHARE_DIR} and ${FIREWALL_STATE_DIR}"
    for ranges in github-egress-ranges cloudflare-egress-ranges; do
        install -m 644 "${BASEDIR}/firewall/${ranges}" "${EGRESS_SHARE_DIR}/${ranges}" ||
            die "Failed to install ${ranges}"
    done
    install -m 755 "${BASEDIR}/firewall/egress" "${EGRESS_BIN}" || die "Failed to install oxidized-egress"
    # Written before the table loads, so that no run picks up a stale one.
    printf '%s\n' "${egress_enforce}" > "${FIREWALL_STATE_DIR}/egress-enforce" ||
        die "Could not write ${FIREWALL_STATE_DIR}/egress-enforce"
}
