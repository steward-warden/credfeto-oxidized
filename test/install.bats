#!/usr/bin/env bats

# ./install on a fresh host and when run again (see helpers/host.bash).

load helpers/host

setup() {
    setup_host
}

@test "a fresh install sets up the units and timers, then runs update" {
    run "${CHECKOUT}/install"

    [ "${status}" -eq 0 ]
    for NAME in ${UNITS}; do
        [ -f "${SYSTEMD_DIR}/${NAME}" ]
        ! grep -q '@[A-Z_]*@' "${SYSTEMD_DIR}/${NAME}" || false
    done
    grep -qx 'OnCalendar=\*-\*-\* \*:17:00' "${SYSTEMD_DIR}/oxidized-update.timer"
    for NAME in ${TIMERS}; do
        [ -f "${STUB_STATE}/systemd/enabled/${NAME}" ]
        [ -f "${STUB_STATE}/systemd/active/${NAME}" ]
        [ -L "${SYSTEMD_DIR}/timers.target.wants/${NAME}" ]
    done
    [ "$(readlink "${UPDATE_LINK}")" = "${CHECKOUT}/update" ]
    [ "$(readlink "${SYNC_LINK}")" = "${CHECKOUT}/firewall/sync" ]
    [ -x "${EGRESS_BIN}" ]
    for KEY in devices deploy; do
        [ -f "${DATA_DIR}/keys/${KEY}_ed25519" ]
        [[ "${output}" == *"Created the ${KEY} key"* ]]
    done
    [ -d "${DATA_DIR}/network-config.git" ]
    assert_call "^chown -R 30000:30000 ${DATA_DIR}$"

    # Then ./update: the runtime config, the stack, the egress table and the
    # records of the applied commit.
    [ "$(call_line 'systemctl daemon-reload')" -lt "$(call_line '^docker compose up')" ]
    cmp -s "${CHECKOUT}/oxidized/config" "${DATA_DIR}/config"
    cmp -s "${CHECKOUT}/oxidized/router.db" "${DATA_DIR}/router.db"
    cmp -s "${CHECKOUT}/oxidized/known_hosts" "${DATA_DIR}/ssh/known_hosts"
    assert_call "^install -m 0640 -o 30000 -g 30000 oxidized/config ${DATA_DIR}/config$"
    [ -f "${STUB_STATE}/stack-up" ]
    [ -f "${STUB_STATE}/nft-oxd_egress" ]
    assert_file_is false "${DATA_DIR}/egress-enforce"
    [ -s "${DATA_DIR}/egress-devices" ]
    assert_file_is "$(checkout_head)" "${STATE_DIR}/update-applied-head"
    assert_file_is "$(checkout_head)" "${DATA_DIR}/firewall-applied-head"
    [[ "${output}" == *"Host set up"*"Update complete"* ]]
}

@test "install twice is a no-op" {
    fresh_install
    BEFORE="$(host_state)"
    clear_calls

    run "${CHECKOUT}/install"

    [ "${status}" -eq 0 ]
    [ "$(host_state)" = "${BEFORE}" ]
    refute_calls '^install .*/etc/systemd/system/'
    refute_calls '^systemctl (daemon-reload|enable|disable|start|stop)'
    refute_calls '^systemctl restart .*\.timer'
    refute_calls '^ssh-keygen '
}

@test "install --no-update sets up the host without running update" {
    run "${CHECKOUT}/install" --no-update

    [ "${status}" -eq 0 ]
    for NAME in ${UNITS}; do
        [ -f "${SYSTEMD_DIR}/${NAME}" ]
    done
    [ -f "${STUB_STATE}/systemd/active/oxidized-update.timer" ]
    refute_calls '^docker compose (pull|up)'
    refute_calls '^oxidized-egress'
    [ ! -e "${STATE_DIR}/update-applied-head" ]
}

@test "install changes nothing when the update minute is invalid" {
    printf 'UPDATE_MINUTE=*/5\n' > "${CHECKOUT}/.env"
    BEFORE="$(host_state)"

    run "${CHECKOUT}/install"

    [ "${status}" -eq 1 ]
    [[ "${output}" == *"not a single minute 0-59"* ]]
    [ "$(host_state)" = "${BEFORE}" ]
}
