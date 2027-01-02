# shellcheck shell=sh
# The firewalld egress policies and ipsets versions before inet oxd_egress
# added: firewall/configure and ./uninstall retire them. Needs log.sh.

# Deletes the old policies and ipsets when firewalld runs and still has any,
# then reloads it once. Their refresh reloaded firewalld every 10 minutes, and
# a firewalld killed mid-reload (for example by the OOM killer) leaves its
# block-everything table behind; after this nothing here reloads firewalld.
retire_firewalld_egress() {
    command -v firewall-cmd >/dev/null 2>&1 || return 0
    firewall-cmd --state >/dev/null 2>&1 || return 0
    retired=false
    for policy in oxd-egress oxd-egress-docker; do
        if firewall-cmd --permanent --info-policy="${policy}" >/dev/null 2>&1; then
            firewall-cmd --permanent --delete-policy="${policy}" >/dev/null || die "Failed to delete policy ${policy}"
            retired=true
        fi
    done
    for ipset in $(firewall-cmd --permanent --get-ipsets); do
        case "${ipset}" in
            oxd-egress-*)
                firewall-cmd --permanent --delete-ipset="${ipset}" >/dev/null || die "Failed to delete ipset ${ipset}"
                retired=true
                ;;
        esac
    done
    if [ "${retired}" = "true" ]; then
        info "Removing the old firewalld egress policies..."
        firewall-cmd --reload >/dev/null || die "Failed to reload firewalld"
    fi
}
