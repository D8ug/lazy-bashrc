#!/usr/bin/env bash
# Entry point for lazy-bashrc. Source this file from ~/.bashrc and /root/.bashrc.

_lazy_resolve_dir() {
    local src="${BASH_SOURCE[0]}"
    while [[ -L "$src" ]]; do
        local dir
        dir="$(cd -P "$(dirname "$src")" && pwd)"
        src="$(readlink "$src")"
        [[ "$src" != /* ]] && src="$dir/$src"
    done
    cd -P "$(dirname "$src")" && pwd
}

LAZY_BASHRC_DIR="$(_lazy_resolve_dir)"
unset -f _lazy_resolve_dir
export LAZY_BASHRC_DIR

# Load defaults first, then repo config.env (or .env), then optional XDG override.
if [[ -f "${LAZY_BASHRC_DIR}/config.env.example" ]]; then
    # shellcheck source=config.env.example
    source "${LAZY_BASHRC_DIR}/config.env.example"
fi
if [[ -f "${LAZY_BASHRC_DIR}/config.env" ]]; then
    # shellcheck source=config.env
    source "${LAZY_BASHRC_DIR}/config.env"
elif [[ -f "${LAZY_BASHRC_DIR}/.env" ]]; then
    source "${LAZY_BASHRC_DIR}/.env"
fi
if [[ -f "${XDG_CONFIG_HOME:-$HOME/.config}/lazy-bashrc/config.env" ]]; then
    source "${XDG_CONFIG_HOME:-$HOME/.config}/lazy-bashrc/config.env"
fi
export LAZY_MAIN_BRANCH="${LAZY_MAIN_BRANCH:-main}"

# Load core runtime.
# shellcheck source=lib/core.sh
source "${LAZY_BASHRC_DIR}/lib/core.sh"

# Map a sourced file to its lhelp category name.
_lazy_category_for_file() {
    local kind="$1"
    local file="$2"
    local base="${file##*/}"
    case "$kind" in
        project) printf '%s commands' "$base" ;;
        local)   printf 'local commands' ;;
        *)       printf '%s commands' "${base%.sh}" ;;
    esac
}

# Source matching files (*.sh by default, or custom extensions) inside a directory.
_lazy_source_dir() {
    local dir="$1"
    local kind="$2"
    shift 2
    [[ -d "$dir" ]] || return 0

    local -a exts=("$@")
    (( ${#exts[@]} > 0 )) || exts=("sh")

    local had_nullglob=0 had_extdebug=0
    shopt -q nullglob && had_nullglob=1
    shopt -q extdebug && had_extdebug=1
    shopt -s nullglob extdebug

    local ext file fn _fn _line _src
    for ext in "${exts[@]}"; do
        for file in "$dir"/*."$ext"; do
            if [[ -f "$file" && -r "$file" ]]; then
                _LAZY_CURRENT_SOURCE="$file"
                _LAZY_CURRENT_CATEGORY="$(_lazy_category_for_file "$kind" "$file")"
                # shellcheck source=/dev/null
                source "$file"

                while IFS= read -r fn; do
                    [[ "$fn" == _* ]] && continue
                    if [[ -z "${_LAZY_CMD_CATEGORY[$fn]:-}" ]]; then
                        _src=""
                        read -r _fn _line _src < <(declare -F "$fn" 2>/dev/null || true)
                        [[ "$_src" == "$file" ]] && _lazy_record_cmd_meta "$fn" "$file" "$_LAZY_CURRENT_CATEGORY"
                    fi
                done < <(compgen -A function)
            elif [[ -L "$file" ]]; then
                printf 'lazy-bashrc: skipping broken or unreadable link: %s\n' "$file" >&2
            fi
        done
    done

    unset _LAZY_CURRENT_SOURCE _LAZY_CURRENT_CATEGORY
    (( had_nullglob )) || shopt -u nullglob
    (( had_extdebug )) || shopt -u extdebug
}

_lazy_source_dir "${LAZY_BASHRC_DIR}/aliases" builtin sh
_lazy_source_dir "${LAZY_BASHRC_DIR}/functions" builtin sh
_lazy_source_dir "${LAZY_PROJECTS_DIR:-${LAZY_BASHRC_DIR}/projects}" project bashrc sh bash
_lazy_source_dir "${LAZY_BASHRC_DIR}/local" local sh
unset -f _lazy_source_dir _lazy_category_for_file
