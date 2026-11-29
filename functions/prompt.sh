# Custom PS1 prompt displaying username, hostname, cwd, git branch, and exit status.
# Set LAZY_PS1_ENABLE=0 in config.env to keep your existing PS1.

_lazy_ps1_git_segment() {
    local branch
    branch="$(git symbolic-ref --short HEAD 2>/dev/null || git rev-parse --short HEAD 2>/dev/null)" || return 0
    [[ -n "$branch" ]] || return 0

    local dirty=""
    if [[ -n "$(git status --porcelain --untracked-files=no 2>/dev/null | head -n 1)" ]]; then
        dirty="*"
    fi
    printf '%s%s' "$branch" "$dirty"
}

_lazy_update_ps1() {
    local rc=$?
    [[ "${LAZY_PS1_ENABLE:-1}" == "1" ]] || return 0

    local use_color=0
    if [[ -z "${NO_COLOR:-}" && "${LAZY_COLOR:-auto}" != "never" && "${TERM:-}" != "dumb" ]]; then
        use_color=1
    fi

    local c_frame="" c_user="" c_cwd="" c_git="" c_ok="" c_err="" c_reset=""
    if (( use_color )); then
        c_frame="\[${LAZY_COLOR_GRAY}\]"
        c_user="\[${LAZY_COLOR_GREEN}\]"
        [[ $EUID -eq 0 ]] && c_user="\[${LAZY_COLOR_RED}\]"
        c_cwd="\[${LAZY_COLOR_CYAN}\]"
        c_git="\[${LAZY_COLOR_MAGENTA}\]"
        c_ok="\[${LAZY_COLOR_GREEN}\]"
        c_err="\[${LAZY_COLOR_RED}\]"
        c_reset="\[${LAZY_COLOR_RESET}\]"
    fi

    local git_seg="" branch_info
    branch_info="$(_lazy_ps1_git_segment)"
    if [[ -n "$branch_info" ]]; then
        [[ "$branch_info" == *\* ]] && (( use_color )) && c_git="\[${LAZY_COLOR_YELLOW}\]"
        git_seg=" ${c_git}(${branch_info})${c_reset}"
    fi

    local status_seg="${c_ok}\\\$${c_reset}"
    if (( rc != 0 )); then
        status_seg="${c_err}[${rc}]\\\$${c_reset}"
    fi

    PS1="${c_frame}╭─${c_reset}${c_user}\u@\h${c_reset} ${c_cwd}\w${c_reset}${git_seg}\n${c_frame}╰─${c_reset}${status_seg} "
}

if [[ $- == *i* && "${LAZY_PS1_ENABLE:-1}" == "1" ]]; then
    if [[ -z "${PROMPT_COMMAND:-}" ]]; then
        PROMPT_COMMAND="_lazy_update_ps1"
    elif [[ ";${PROMPT_COMMAND};" != *";_lazy_update_ps1;"* ]]; then
        PROMPT_COMMAND="_lazy_update_ps1;${PROMPT_COMMAND#;}"
    fi
    _lazy_update_ps1
fi
