#!/usr/bin/env bash
# Core runtime for lazy-bashrc:
#   - Blue command tracing to stderr with nested indentation
#   - Composable aliases & functions via lazy_alias / lazy_register / lazy_run
#   - Dry-run wrapper via `dr <command>`

# Reset registry on source so reloading ~/.bashrc stays clean and idempotent.
declare -gA _LAZY_FUNCTIONS=()
declare -gA _LAZY_CMD_CATEGORY=()
declare -gA _LAZY_CMD_SOURCE=()
declare -gA _LAZY_CMD_EXPANSION=()
declare -gA _LAZY_CMD_DOC=()
declare -ga _LAZY_CATEGORIES=()
: "${_LAZY_DEPTH:=0}"
: "${LAZY_DRY_RUN:=0}"

# Validate a shell function/alias name.
_lazy_valid_name() {
    local name="$1"
    [[ "$name" =~ ^[a-zA-Z_][a-zA-Z0-9_-]*$ ]]
}

# ANSI color constants and lookup table for log_color / log_<color> helpers.
LAZY_COLOR_RESET=$'\033[0m'
LAZY_COLOR_RED=$'\033[1;31m'
LAZY_COLOR_GREEN=$'\033[1;32m'
LAZY_COLOR_YELLOW=$'\033[1;33m'
LAZY_COLOR_BLUE=$'\033[1;34m'
LAZY_COLOR_MAGENTA=$'\033[1;35m'
LAZY_COLOR_CYAN=$'\033[1;36m'
LAZY_COLOR_GRAY=$'\033[0;90m'

declare -gA _LAZY_COLORS=(
    [red]="$LAZY_COLOR_RED"
    [green]="$LAZY_COLOR_GREEN"
    [yellow]="$LAZY_COLOR_YELLOW"
    [blue]="$LAZY_COLOR_BLUE"
    [magenta]="$LAZY_COLOR_MAGENTA"
    [cyan]="$LAZY_COLOR_CYAN"
    [gray]="$LAZY_COLOR_GRAY"
)

# Return 0 if ANSI color should be emitted on stderr, 1 otherwise.
_lazy_use_color() {
    [[ -n "${NO_COLOR:-}" ]] && return 1
    case "${LAZY_COLOR:-auto}" in
        never)  return 1 ;;
        always) return 0 ;;
        *)      [[ -t 2 ]] ;;
    esac
}

# Print a message to stderr in the given color name (e.g. blue, red) or ANSI sequence.
# Usage: log_color <color> <message...>
log_color() {
    if [[ $# -lt 2 ]]; then
        printf 'Usage: log_color <color> <message...>\n' >&2
        return 2
    fi

    local color_spec="$1"
    shift
    local msg="$*"
    local color="${_LAZY_COLORS[$color_spec]:-$color_spec}"

    if [[ -n "$color" ]] && _lazy_use_color; then
        printf '%s%s%s\n' "$color" "$msg" "$LAZY_COLOR_RESET" >&2
    else
        printf '%s\n' "$msg" >&2
    fi
}

# Convenience helpers: log_red, log_green, log_yellow, log_blue, log_magenta, log_cyan, log_gray
for _lazy_color_name in "${!_LAZY_COLORS[@]}"; do
    unalias "log_${_lazy_color_name}" 2>/dev/null || true
    eval "log_${_lazy_color_name}() { log_color ${_lazy_color_name} \"\$*\"; }"
    _LAZY_CMD_CATEGORY["log_${_lazy_color_name}"]="core commands"
    _LAZY_CMD_SOURCE["log_${_lazy_color_name}"]="${BASH_SOURCE[0]}"
    _LAZY_CMD_DOC["log_${_lazy_color_name}"]="Print a message to stderr in ${_lazy_color_name} (shorthand for log_color ${_lazy_color_name})."
done
unset _lazy_color_name

# Format command + arguments into a single readable, shell-safe line.
_lazy_format_cmd() {
    local out="" arg q
    for arg in "$@"; do
        if [[ -n "$arg" && "$arg" =~ ^[a-zA-Z0-9_./:=,@+-]+$ ]]; then
            q="$arg"
        else
            printf -v q '%q' "$arg"
        fi
        if [[ -z "$out" ]]; then
            out="$q"
        else
            out+=" $q"
        fi
    done
    printf '%s' "$out"
}

# Print the command to stderr in blue, indented according to _LAZY_DEPTH.
_lazy_print_cmd() {
    local depth="${_LAZY_DEPTH:-0}"
    local indent_unit="${LAZY_INDENT-  }"
    local indent=""
    local i
    for (( i = 0; i < depth; i++ )); do
        indent+="$indent_unit"
    done

    local prefix="${LAZY_TRACE_PREFIX:-}"
    local formatted
    formatted="$(_lazy_format_cmd "$@")"
    local line="${indent}${prefix}${formatted}"
    log_color "${LAZY_COLOR_CODE:-blue}" "$line"
}

# Record source file and category metadata for a command.
_lazy_record_cmd_meta() {
    local fn="$1"
    local src="${2:-${_LAZY_CURRENT_SOURCE:-}}"
    local cat="${3:-${_LAZY_CURRENT_CATEGORY:-}}"
    [[ -n "$src" && -z "${_LAZY_CMD_SOURCE[$fn]:-}" ]] && _LAZY_CMD_SOURCE["$fn"]="$src"
    if [[ -n "$cat" && -z "${_LAZY_CMD_CATEGORY[$fn]:-}" ]]; then
        _LAZY_CMD_CATEGORY["$fn"]="$cat"
        local existing found=0
        for existing in "${_LAZY_CATEGORIES[@]}"; do
            [[ "$existing" == "$cat" ]] && { found=1; break; }
        done
        (( found )) || _LAZY_CATEGORIES+=("$cat")
    fi
}

# Attach or override documentation text for a command (used by lhelp).
lazy_doc() {
    if [[ $# -lt 2 ]]; then
        printf 'Usage: lazy_doc <command> <doc...>\n' >&2
        return 2
    fi
    local cmd="$1"
    shift
    _LAZY_CMD_DOC["$cmd"]="$*"
}

# Register one or more custom functions so `lazy_run` and `dr` trace into them.
lazy_register() {
    local fn
    for fn in "$@"; do
        if ! _lazy_valid_name "$fn"; then
            printf 'lazy-bashrc: invalid function name: %s\n' "$fn" >&2
            return 1
        fi
        _LAZY_FUNCTIONS["$fn"]=1
        _lazy_record_cmd_meta "$fn"
    done
}

# Print a command in blue and execute it in the current shell.
# Registered lazy-bashrc functions are stepped into even during dry-run (`dr`)
# so full nested traces are printed without running leaf system commands.
lazy_run() {
    [[ $# -eq 0 ]] && return 0
    _lazy_print_cmd "$@"

    if [[ -n "${_LAZY_FUNCTIONS[$1]:-}" ]]; then
        local _prev_depth="${_LAZY_DEPTH:-0}"
        _LAZY_DEPTH=$(( _prev_depth + 1 ))
        local rc=0
        "$@" || rc=$?
        _LAZY_DEPTH="$_prev_depth"
        return "$rc"
    fi

    if [[ "${LAZY_DRY_RUN:-0}" == "1" ]]; then
        return 0
    fi

    "$@"
}

# Define a composable lazy alias backed by a registered Bash function.
# Usage:
#   lazy_alias sai sudo apt install
#   lazy_alias sai "sudo apt install"
lazy_alias() {
    if [[ $# -lt 2 ]]; then
        printf 'Usage: lazy_alias <name> <command...>\n' >&2
        return 2
    fi

    local name="$1"
    shift

    if ! _lazy_valid_name "$name"; then
        printf 'lazy-bashrc: invalid alias name: %s\n' "$name" >&2
        return 1
    fi

    local -a base_cmd=()
    if [[ $# -eq 1 && "$1" == *[[:space:]]* ]]; then
        read -ra base_cmd <<< "$1"
    else
        base_cmd=("$@")
    fi

    local quoted_cmd="" tok
    for tok in "${base_cmd[@]}"; do
        printf -v tok '%q' "$tok"
        quoted_cmd+="${tok} "
    done

    # Remove any pre-existing shell alias so Bash parses the function definition cleanly.
    unalias "$name" 2>/dev/null || true
    eval "${name}() { lazy_run ${quoted_cmd}\"\$@\"; }"
    _LAZY_CMD_EXPANSION["$name"]="$(_lazy_format_cmd "${base_cmd[@]}")"
    lazy_register "$name"
}

# Dry-run wrapper: prints the commands that would execute without running them.
# Usage: dr <command> [args...]
dr() {
    if [[ $# -eq 0 ]]; then
        printf 'Usage: dr <command> [args...]\n' >&2
        return 2
    fi

    local _prev_dry="${LAZY_DRY_RUN:-0}"
    LAZY_DRY_RUN=1
    local rc=0

    if [[ -n "${_LAZY_FUNCTIONS[$1]:-}" ]]; then
        "$@" || rc=$?
    else
        _lazy_print_cmd "$@"
    fi

    LAZY_DRY_RUN="$_prev_dry"
    return "$rc"
}

# Prompt for [y/n] confirmation on stderr before continuing.
# Usage: validate <question>
validate() {
    local question="$*"
    question="${question%\?}"
    local prompt="are you sure?"
    [[ -n "$question" ]] && prompt+=" ${question}?"
    prompt+=" [y/n] "

    if _lazy_use_color; then
        printf '%s%s%s' "${LAZY_COLOR_YELLOW:-$'\033[1;33m'}" "$prompt" "${LAZY_COLOR_RESET:-$'\033[0m'}" >&2
    else
        printf '%s' "$prompt" >&2
    fi

    local reply=""
    read -r reply || return 1
    case "$reply" in
        [yY]|[yY][eE][sS]) return 0 ;;
        *) return 1 ;;
    esac
}

# Read a trimmed non-empty input line (from args if given, else with a styled prompt).
# Usage: lazy_prompt <label> [args...]  -> stores result in _LAZY_PROMPT_VAL
lazy_prompt() {
    local label="$1"
    shift
    local val="$*"

    if [[ -z "$val" ]]; then
        local c_frame="" c_label="" c_arrow="" c_reset=""
        if _lazy_use_color; then
            c_frame="$LAZY_COLOR_GRAY"
            c_label="$LAZY_COLOR_CYAN"
            c_arrow="$LAZY_COLOR_MAGENTA"
            c_reset="$LAZY_COLOR_RESET"
        fi

        printf '%s╭─ %s%s%s\n' "$c_frame" "$c_label" "$label" "$c_reset" >&2
        if [[ -t 0 ]]; then
            local p_arrow="╰─› "
            if [[ -n "$c_frame" ]]; then
                p_arrow=$'\001'"${c_frame}"$'\002╰─\001'"${c_arrow}"$'\002› \001'"${c_reset}"$'\002'
            fi
            read -r -e -p "$p_arrow" val || return 1
        else
            printf '%s╰─%s› %s' "$c_frame" "$c_arrow" "$c_reset" >&2
            read -r val || return 1
        fi
    fi

    val="${val#"${val%%[![:space:]]*}"}"
    val="${val%"${val##*[![:space:]]}"}"
    [[ -n "$val" ]] || return 1
    _LAZY_PROMPT_VAL="$val"
}

# Register core runtime commands in lhelp metadata.
for _lazy_core_fn in log_color lazy_register lazy_run lazy_alias lazy_doc dr validate lazy_prompt; do
    _lazy_record_cmd_meta "$_lazy_core_fn" "${BASH_SOURCE[0]}" "core commands"
done
unset _lazy_core_fn
