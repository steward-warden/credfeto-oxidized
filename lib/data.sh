# shellcheck shell=sh
# The stack's data in DATA_DIR (data_dir in state.sh) and the container user
# that owns it. Needs log.sh and env.sh.

# Prints the Oxidized image docker-compose.yml runs (OXIDIZED_TAG in .env,
# else latest).
oxidized_image() {
    tag="$(env_value OXIDIZED_TAG)"
    printf 'oxidized/oxidized:%s\n' "${tag:-latest}"
}

# Sets OX_UID and OX_GID to the container's own unprivileged user, taken from
# the image rather than hard-coded, so DATA_DIR stays usable across image
# changes.
container_owner() {
    image="$(oxidized_image)"
    # shellcheck disable=SC2034 # used by the scripts that call this
    OX_UID="$(docker run --rm --entrypoint id "${image}" -u oxidized)" || die "Failed to read the oxidized uid from ${image}"
    # shellcheck disable=SC2034 # used by the scripts that call this
    OX_GID="$(docker run --rm --entrypoint id "${image}" -g oxidized)" || die "Failed to read the oxidized gid from ${image}"
}
