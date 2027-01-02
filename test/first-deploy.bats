#!/usr/bin/env bats

# The first deploy of the host script contract from the existing timer, on a
# host set up by the versions before it (see helpers/host.bash): ./update and
# firewall/configure installed the units, oxidized-update.service still sets
# OXIDIZED_UPDATE_TRIGGER=timer, and the applied-commit record is in
# /var/lib/oxidized-update (or, on a host that never ran that version, is
# missing).

load helpers/host

setup() {
    setup_host
    OLD_HEAD="$(checkout_head)"

    printf '# old\n[Service]\nEnvironment=OXIDIZED_UPDATE_TRIGGER=timer\n' > "${SYSTEMD_DIR}/oxidized-update.service"
    printf '# old\n[Timer]\nOnCalendar=*-*-* *:17:00\n[Install]\nWantedBy=timers.target\n' > "${SYSTEMD_DIR}/oxidized-update.timer"
    for NAME in oxidized-egress-refresh.service oxidized-egress-refresh.timer oxidized-firewall-sync.service \
        oxidized-firewall-sync.timer; do
        cp "${CHECKOUT}/systemd/${NAME}" "${SYSTEMD_DIR}/${NAME}"
    done
    for NAME in ${TIMERS}; do
        systemctl enable --now "${NAME}"
    done
    ln -s "${CHECKOUT}/update" "${UPDATE_LINK}"
    ln -s "${CHECKOUT}/firewall/sync" "${SYNC_LINK}"
    cp "${CHECKOUT}/firewall/egress" "${EGRESS_BIN}"
    mkdir -p "${SHARE_DIR}" "${LEGACY_STATE_DIR}" "${DATA_DIR}/keys" "${DATA_DIR}/crashes" "${DATA_DIR}/ssh" \
        "${DATA_DIR}/network-config.git"
    cp "${CHECKOUT}/firewall/github-egress-ranges" "${CHECKOUT}/firewall/cloudflare-egress-ranges" "${SHARE_DIR}/"
    for KEY in devices deploy; do
        printf 'old key\n' > "${DATA_DIR}/keys/${KEY}_ed25519"
    done
    cp "${CHECKOUT}/oxidized/config" "${CHECKOUT}/oxidized/router.db" "${DATA_DIR}/"
    printf 'false\n' > "${DATA_DIR}/egress-enforce"
    printf '%s\n' "${OLD_HEAD}" > "${DATA_DIR}/firewall-applied-head"
    printf '%s\n' "${OLD_HEAD}" > "${LEGACY_STATE_DIR}/update-applied-head"
    : > "${STUB_STATE}/stack-up"
    : > "${STUB_STATE}/nft-oxd_egress"
    clear_calls
}

# Fails unless the host is set up as ./install sets it up, with the applied
# commit recorded in the new state directory and the old one gone.
assert_contract_host() {
    local unit
    for unit in ${UNITS}; do
        cmp -s "${CHECKOUT}/systemd/${unit}" "${SYSTEMD_DIR}/${unit}" || [ "${unit}" = "oxidized-update.timer" ]
    done
    ! grep -q '^# old' "${SYSTEMD_DIR}/oxidized-update.timer" || false
    ! grep -q OXIDIZED_UPDATE_TRIGGER "${SYSTEMD_DIR}/oxidized-update.service" || false
    grep -qx 'OnCalendar=\*-\*-\* \*:17:00' "${SYSTEMD_DIR}/oxidized-update.timer"
    for unit in ${TIMERS}; do
        [ -f "${STUB_STATE}/systemd/active/${unit}" ]
    done
    [ -f "${STUB_STATE}/stack-up" ]
    [ ! -e "${LEGACY_STATE_DIR}" ]
    assert_file_is "$(checkout_head)" "${STATE_DIR}/update-applied-head"
    assert_file_is "$(checkout_head)" "${DATA_DIR}/firewall-applied-head"
    # The keys are kept.
    assert_file_is 'old key' "${DATA_DIR}/keys/devices_ed25519"
}

# Fails unless a second timer run finds nothing to do.
assert_next_run_idle() {
    clear_calls
    run_timer_update
    [ "${status}" -eq 0 ]
    refute_calls '^systemctl '
    refute_calls '^oxidized-egress'
    [[ "${output}" == *"(no new commits)"* ]]
}

@test "the first timer update applies the contract commit and moves the old record" {
    # The commit that brings the contract in changes ./install.
    push_change install

    run_timer_update

    [ "${status}" -eq 0 ]
    [[ "${output}" == *"Moving the state in ${LEGACY_STATE_DIR}"* ]]
    [[ "${output}" == *"Running ./install --no-update"* ]]
    assert_call '^systemctl daemon-reload'
    assert_contract_host
    [ "$(checkout_head)" = "$(upstream_head)" ]
    assert_next_run_idle
}

@test "the first timer update on a host with no applied-commit record sets the host up" {
    rm -r "${LEGACY_STATE_DIR}"

    run_timer_update

    [ "${status}" -eq 0 ]
    [[ "${output}" == *"No usable record of an applied commit"* ]]
    [[ "${output}" == *"Running ./install --no-update"* ]]
    assert_contract_host
    assert_next_run_idle
}

@test "the contract commit pulled first by firewall/sync is applied by the next timer update" {
    push_change install

    run_timer_sync
    [ "${status}" -eq 0 ]
    [ "$(checkout_head)" = "$(upstream_head)" ]
    grep -q '^# old' "${SYSTEMD_DIR}/oxidized-update.timer"
    clear_calls

    run_timer_update

    [ "${status}" -eq 0 ]
    [[ "${output}" == *"Running ./install --no-update"* ]]
    assert_contract_host
    assert_next_run_idle
}

@test "a record in both directories keeps the new one and removes the old" {
    mkdir -p "${STATE_DIR}"
    printf '%s\n' "$(checkout_head)" > "${STATE_DIR}/update-applied-head"
    printf 'stale\n' > "${LEGACY_STATE_DIR}/update-applied-head"
    printf 'other\n' > "${LEGACY_STATE_DIR}/other-state"

    run "${CHECKOUT}/install" --no-update

    [ "${status}" -eq 0 ]
    [ ! -e "${LEGACY_STATE_DIR}" ]
    assert_file_is "$(checkout_head)" "${STATE_DIR}/update-applied-head"
    assert_file_is other "${STATE_DIR}/other-state"
}

@test "update reads a record still in the old directory" {
    # The units as ./install renders them (which moves the old record), then
    # the record of this commit back in the old place only.
    run "${CHECKOUT}/install" --no-update
    [ "${status}" -eq 0 ]
    rm -f "${STATE_DIR}/update-applied-head"
    mkdir -p "${LEGACY_STATE_DIR}"
    printf '%s\n' "$(checkout_head)" > "${LEGACY_STATE_DIR}/update-applied-head"
    clear_calls

    run_timer_update

    [ "${status}" -eq 0 ]
    [[ "${output}" == *"(no new commits)"* ]]
    refute_calls '^systemctl '
    assert_file_is "$(checkout_head)" "${LEGACY_STATE_DIR}/update-applied-head"
}
