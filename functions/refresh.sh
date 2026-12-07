# Refresh helper function: runs refresh.sh and reloads ~/.bashrc in the current shell.

refresh() {
    local rc="${1:-${HOME}/.bashrc}"
    local refresh_script="${LAZY_BASHRC_DIR}/refresh.sh"
    if [[ ! -x "$refresh_script" ]]; then
        if [[ "${LAZY_DRY_RUN:-0}" == "1" ]] || chmod +x "$refresh_script" 2>/dev/null; then
            _lazy_print_cmd chmod +x "$refresh_script"
        fi
    fi
    if [[ -x "$refresh_script" ]]; then
        lazy_run "$refresh_script" --quiet || return 1
    else
        lazy_run bash "$refresh_script" --quiet || return 1
    fi
    if [[ -f "$rc" ]]; then
        # shellcheck source=/dev/null
        lazy_run source "$rc"
    else
        # shellcheck source=../init.sh
        lazy_run source "${LAZY_BASHRC_DIR}/init.sh"
    fi
}
lazy_register refresh
