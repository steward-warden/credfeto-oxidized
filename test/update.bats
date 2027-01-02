#!/usr/bin/env bats

# ./update run by oxidized-update.timer and by hand, after ./install (see
# helpers/host.bash).

load helpers/host

setup() {
    setup_host
    fresh_install
    clear_calls
}

@test "a timer run with nothing new touches no units" {
    BEFORE="$(host_state)"

    run_timer_update

    [ "${status}" -eq 0 ]
    refute_calls '^systemctl '
    refute_calls '^install '
    refute_calls '^oxidized-egress'
    [ "$(host_state)" = "${BEFORE}" ]
    assert_call '^docker compose pull'
    assert_call '^docker compose up -d'
    [[ "${output}" == *"Update complete (no new commits)"* ]]
}

@test "a manual update with nothing new does no set-up" {
    # Drift, which only ./install or the next commit repairs.
    printf 'edited by hand\n' > "${DATA_DIR}/router.db"
    BEFORE="$(host_state)"

    run "${CHECKOUT}/update"

    [ "${status}" -eq 0 ]
    refute_calls '^systemctl '
    refute_calls '^install '
    refute_calls '^chown '
    refute_calls '^oxidized-egress'
    [ "$(host_state)" = "${BEFORE}" ]
    assert_call '^docker compose pull'
    [[ "${output}" == *"(no new commits)"* ]]
}

@test "a unit-only commit firewall/sync pulled first is applied by the next timer update" {
    push_change systemd/oxidized-egress-refresh.timer
    NEW_TIMER="$(cat "${UPSTREAM}/systemd/oxidized-egress-refresh.timer")"

    run_timer_sync
    [ "${status}" -eq 0 ]
    [ "$(checkout_head)" = "$(upstream_head)" ]
    [ "$(cat "${SYSTEMD_DIR}/oxidized-egress-refresh.timer")" != "${NEW_TIMER}" ]
    # Not under firewall/, so the sync only moved its own record on.
    assert_file_is "$(upstream_head)" "${DATA_DIR}/firewall-applied-head"
    clear_calls

    run_timer_update

    [ "${status}" -eq 0 ]
    [ "$(cat "${SYSTEMD_DIR}/oxidized-egress-refresh.timer")" = "${NEW_TIMER}" ]
    assert_call '^systemctl daemon-reload'
    assert_call '^systemctl restart .*oxidized-egress-refresh.timer'
    assert_file_is "$(upstream_head)" "${STATE_DIR}/update-applied-head"
}

@test "a router.db commit is copied to DATA_DIR by the next timer update" {
    printf 'office-switch-main.network.lan:routeros\n' >> "${UPSTREAM}/oxidized/router.db"
    git -C "${UPSTREAM}" commit --quiet -am "add a device"
    git -C "${UPSTREAM}" push --quiet origin main

    run_timer_update

    [ "${status}" -eq 0 ]
    cmp -s "${UPSTREAM}/oxidized/router.db" "${DATA_DIR}/router.db"
    grep -qx 'office-switch-main.network.lan' "${DATA_DIR}/egress-devices"
    refute_calls '^systemctl (daemon-reload|enable)'
    assert_file_is "$(upstream_head)" "${STATE_DIR}/update-applied-head"
}

@test "a router.db the csv map can't use stops the update before it is copied" {
    printf 'no-model.network.lan:\n' >> "${UPSTREAM}/oxidized/router.db"
    git -C "${UPSTREAM}" commit --quiet -am "bad device line"
    git -C "${UPSTREAM}" push --quiet origin main
    APPLIED="$(checkout_head)"

    run_timer_update

    [ "${status}" -ne 0 ]
    [[ "${output}" == *"fix oxidized/router.db first"* ]]
    ! cmp -s "${UPSTREAM}/oxidized/router.db" "${DATA_DIR}/router.db" || false
    assert_file_is "${APPLIED}" "${STATE_DIR}/update-applied-head"
}

@test "a firewall commit is loaded by firewall/sync without touching units" {
    push_change firewall/github-egress-ranges

    run_timer_sync

    [ "${status}" -eq 0 ]
    assert_call '^oxidized-egress'
    assert_call '^runuser -u .* git -C .* pull --ff-only'
    refute_calls '^systemctl '
    cmp -s "${UPSTREAM}/firewall/github-egress-ranges" "${SHARE_DIR}/github-egress-ranges"
    assert_file_is "$(upstream_head)" "${DATA_DIR}/firewall-applied-head"
}

@test "firewall/sync skips while another job holds the update lock" {
    push_change firewall/github-egress-ranges

    run flock "${LOCK_FILE}" "${SYNC_LINK}"

    [ "${status}" -eq 0 ]
    [[ "${output}" == *"./update is running; skipping"* ]]
    [ "$(checkout_head)" != "$(upstream_head)" ]
}

@test "a manual update while another job holds the update lock stops as already running" {
    push_change docker-compose.yml

    run flock "${LOCK_FILE}" "${CHECKOUT}/update"

    [ "${status}" -eq 1 ]
    [[ "${output}" == *"Another update is already running"* ]]
    [ "$(checkout_head)" != "$(upstream_head)" ]
    refute_calls '^docker '
}

@test "a failed run leaves the state file, and the next run applies the commit" {
    APPLIED="$(checkout_head)"
    push_change firewall/configure

    STUB_DOCKER_FAIL="compose up" run "${CHECKOUT}/update"

    [ "${status}" -ne 0 ]
    [ "$(checkout_head)" = "$(upstream_head)" ]
    assert_file_is "${APPLIED}" "${STATE_DIR}/update-applied-head"

    clear_calls
    run "${CHECKOUT}/update"

    [ "${status}" -eq 0 ]
    assert_call '^oxidized-egress'
    assert_file_is "$(upstream_head)" "${STATE_DIR}/update-applied-head"
}
