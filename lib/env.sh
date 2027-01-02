# shellcheck shell=sh
# Reading settings from the stack's .env (ENV_FILE).

# The last assignment of $1 in .env, trimmed and without surrounding quotes.
env_value() {
    grep -E "^[[:space:]]*$1[[:space:]]*=" "${ENV_FILE}" 2>/dev/null | tail -n 1 | cut -d= -f2- |
        sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e 's/^"\(.*\)"$/\1/' -e "s/^'\(.*\)'$/\1/"
}
