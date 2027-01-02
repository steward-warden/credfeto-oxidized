#!/usr/bin/env bats

# ./reset (see helpers/host.bash).

load helpers/host

setup() {
    setup_host
}

@test "reset ends in the same state as a fresh install" {
    fresh_install
    FRESH="$(host_state)"
    # Drift: a unit edited by hand, a timer disabled, the link, the
    # applied-commit record and the egress table gone.
    printf '# edited by hand\n' >> "${SYSTEMD_DIR}/oxidized-firewall-sync.timer"
    systemctl disable --now oxidized-egress-refresh.timer
    rm -f "${UPDATE_LINK}" "${STATE_DIR}/update-applied-head" "${STUB_STATE}/nft-oxd_egress"
    clear_calls

    run "${CHECKOUT}/reset"

    [ "${status}" -eq 0 ]
    [ "$(host_state)" = "${FRESH}" ]
    [ "$(call_line '^docker compose down')" -lt "$(call_line '^systemctl daemon-reload')" ]
    [[ "${output}" == *"Uninstalled"*"Host set up"*"Update complete"* ]]
    refute_calls '^ssh-keygen '
}
