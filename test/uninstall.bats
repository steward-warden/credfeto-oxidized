#!/usr/bin/env bats

# ./uninstall [--purge] after ./install (see helpers/host.bash).

load helpers/host

setup() {
    setup_host
    fresh_install
    # What the host has of its own: a unit, and a backup in the local repo.
    printf '[Service]\nExecStart=/bin/true\n' > "${SYSTEMD_DIR}/other.service"
    printf 'backup\n' > "${DATA_DIR}/network-config.git/backup"
    # State of the versions before the host script contract, were any left.
    mkdir -p "${LEGACY_STATE_DIR}"
    : > "${LEGACY_STATE_DIR}/update-applied-head"
    : > "${LEGACY_EGRESS_REFRESH_BIN}"
    # The firewalld egress policy older versions added.
    printf 'oxd-egress\n' > "${FIREWALL}/permanent/policies"
    clear_calls
}

# Fails if anything ./install or ./update set up is left.
assert_nothing_left() {
    local unit file
    for unit in ${UNITS}; do
        [ -z "$(find "${SYSTEMD_DIR}" -name "${unit}")" ]
        [ ! -e "${STUB_STATE}/systemd/enabled/${unit}" ]
        [ ! -e "${STUB_STATE}/systemd/active/${unit}" ]
    done
    [ ! -e "${UPDATE_LINK}" ]
    [ ! -L "${UPDATE_LINK}" ]
    [ ! -e "${SYNC_LINK}" ]
    [ ! -L "${SYNC_LINK}" ]
    [ ! -e "${EGRESS_BIN}" ]
    [ ! -e "${LEGACY_EGRESS_REFRESH_BIN}" ]
    [ ! -e "${STATE_DIR}" ]
    [ ! -e "${LEGACY_STATE_DIR}" ]
    [ ! -e "${SHARE_DIR}" ]
    for file in egress-enforce egress-devices firewall-applied-head; do
        [ ! -e "${DATA_DIR}/${file}" ]
    done
    [ ! -e "${STUB_STATE}/nft-oxd_egress" ]
    [ ! -s "${FIREWALL}/runtime/policies" ]
    [ ! -e "${STUB_STATE}/stack-up" ]
    assert_call '^docker compose down'
    [ -f "${SYSTEMD_DIR}/other.service" ]
}

@test "uninstall removes everything the repo set up and keeps the data and .env" {
    run "${CHECKOUT}/uninstall"

    [ "${status}" -eq 0 ]
    assert_nothing_left
    [ "$(cat "${DATA_DIR}/network-config.git/backup")" = "backup" ]
    [ -f "${DATA_DIR}/keys/devices_ed25519" ]
    [ -f "${DATA_DIR}/config" ]
    [ -f "${CHECKOUT}/.env" ]
}

@test "uninstall --purge removes the data and .env too" {
    run "${CHECKOUT}/uninstall" --purge

    [ "${status}" -eq 0 ]
    assert_nothing_left
    [ ! -e "${DATA_DIR}" ]
    [ ! -e "${CHECKOUT}/.env" ]
}
