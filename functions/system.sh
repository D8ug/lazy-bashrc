# System, ownership, and file utilities

# Return 0 if current effective user is root.
am_root() {
    [[ "$(whoami)" == "root" ]]
}

# Rerun the previous interactive shell command with sudo.
# Expands lazy_alias and shell aliases so `sudo` receives the real command.
plz() {
    local last_cmd
    last_cmd="$(fc -ln -1 -1 2>/dev/null || true)"
    last_cmd="${last_cmd#"${last_cmd%%[![:space:]]*}"}"
    last_cmd="${last_cmd%"${last_cmd##*[![:space:]]}"}"

    if [[ -z "$last_cmd" || "$last_cmd" == "plz" || "$last_cmd" == "dr plz" ]]; then
        last_cmd="$(fc -ln -2 -2 2>/dev/null || true)"
        last_cmd="${last_cmd#"${last_cmd%%[![:space:]]*}"}"
        last_cmd="${last_cmd%"${last_cmd##*[![:space:]]}"}"
    fi

    if [[ -z "$last_cmd" || "$last_cmd" == "plz" || "$last_cmd" == "dr plz" ]]; then
        printf 'plz: no previous command found\n' >&2
        return 1
    fi

    if [[ "$last_cmd" == *[\|\&\;\<\>]* ]]; then
        [[ "$last_cmd" == sudo\ * ]] && last_cmd="${last_cmd#sudo }"
        lazy_run sudo bash -c "$last_cmd"
        return $?
    fi

    local -a cmd_parts=()
    eval "cmd_parts=($last_cmd)"
    (( ${#cmd_parts[@]} )) || return 1

    [[ "${cmd_parts[0]}" == "sudo" ]] && cmd_parts=("${cmd_parts[@]:1}")

    local hops=0 head_cmd
    local -a expanded=()
    while (( hops < 10 && ${#cmd_parts[@]} > 0 )); do
        head_cmd="${cmd_parts[0]}"
        if [[ -n "${_LAZY_ALIAS_CMDS[$head_cmd]:-}" ]]; then
            eval "expanded=(${_LAZY_ALIAS_CMDS[$head_cmd]})"
            cmd_parts=("${expanded[@]}" "${cmd_parts[@]:1}")
            hops=$(( hops + 1 ))
        elif [[ -n "${BASH_ALIASES[$head_cmd]:-}" ]]; then
            eval "expanded=(${BASH_ALIASES[$head_cmd]})"
            cmd_parts=("${expanded[@]}" "${cmd_parts[@]:1}")
            hops=$(( hops + 1 ))
        else
            break
        fi
    done

    (( ${#cmd_parts[@]} )) || return 1
    [[ "${cmd_parts[0]}" == "sudo" ]] && cmd_parts=("${cmd_parts[@]:1}")
    (( ${#cmd_parts[@]} )) || return 1

    local cmd_kind
    cmd_kind="$(type -t "${cmd_parts[0]}" 2>/dev/null || true)"
    case "$cmd_kind" in
        builtin|keyword)
            printf "plz: cannot run shell %s '%s' with sudo\n" "$cmd_kind" "${cmd_parts[0]}" >&2
            return 1
            ;;
        function)
            printf "plz: '%s' is a shell function and cannot be run with sudo\n" "${cmd_parts[0]}" >&2
            return 1
            ;;
    esac

    lazy_run sudo "${cmd_parts[@]}"
}
lazy_register plz

# Fuzzy-select files in the current directory with fzf and copy them into ./gocha/.
fuzzy_cp() {
    command -v fzf >/dev/null 2>&1 || { printf 'fuzzy_cp: fzf is required (install with: sai fzf)\n' >&2; return 1; }
    local -a fzf_opts=(-m --height 40% --reverse --prompt="copy> ")
    (( $# )) && fzf_opts+=(--query "$*" --select-1 --exit-0)
    local -a files=()
    mapfile -t files < <(find . -mindepth 1 \( -name .git -prune -o -path ./gocha -prune \) -o -type f -print | sed 's|^\./||' | sort | fzf "${fzf_opts[@]}")
    (( ${#files[@]} )) || return 1
    [[ -d ./gocha ]] || lazy_run mkdir -p ./gocha
    lazy_run cp -- "${files[@]}" ./gocha/
}
lazy_register fuzzy_cp
lazy_alias fcp fuzzy_cp

_lazy_own() {
    local -a flags=()
    [[ "${1:-}" == "-R" ]] && { flags=(-R); shift; }
    if [[ $# -eq 0 ]]; then
        printf 'Usage: %s <path...>\n' "${FUNCNAME[1]}" >&2
        return 2
    fi
    local owner="${SUDO_USER:-$(id -un)}"
    local group
    group="$(id -gn "$owner")"
    if am_root; then
        lazy_run chown "${flags[@]}" "${owner}:${group}" "$@"
    else
        lazy_run sudo chown "${flags[@]}" "${owner}:${group}" "$@"
    fi
}

own()  { _lazy_own "$@"; }
ownr() { _lazy_own -R "$@"; }
lazy_register own ownr
