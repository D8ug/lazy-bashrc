# Interactive fuzzy command browser and direct documentation lookup (`lazy-help`).

_lazy_help_use_color() {
    [[ -n "${NO_COLOR:-}" ]] && return 1
    case "${LAZY_COLOR:-auto}" in
        never)  return 1 ;;
        always) return 0 ;;
        *)      [[ -t 1 ]] ;;
    esac
}

# Parse contiguous `# ...` comment blocks preceding functions and lazy_alias calls.
# Populates associative array `_LAZY_HELP_FILE_DOCS[cmd]`.
_lazy_help_load_file_docs() {
    local -A seen_files=()
    local -a unique_files=()
    local f
    for f in "$@"; do
        [[ -n "$f" && -r "$f" && -z "${seen_files[$f]:-}" ]] || continue
        seen_files["$f"]=1
        unique_files+=("$f")
    done
    (( ${#unique_files[@]} )) || return 0

    local cmd doc
    while IFS=$'\t' read -r cmd doc; do
        [[ -n "$cmd" && -n "$doc" ]] || continue
        doc="${doc//\\n/$'\n'}"
        _LAZY_HELP_FILE_DOCS["$cmd"]="$doc"
    done < <(
        awk '
            function emit_doc(name) {
                if (name != "" && buf != "") {
                    gsub(/\n/, "\\n", buf)
                    printf "%s\t%s\n", name, buf
                }
                buf = ""
            }
            FNR == 1 { buf = "" }
            /^[[:space:]]*$/ { buf = ""; next }
            /^[[:space:]]*#/ {
                line = $0
                sub(/^[[:space:]]*#[[:space:]]?/, "", line)
                if (line ~ /^shellcheck[[:space:]]/) next
                buf = (buf == "" ? line : buf "\n" line)
                next
            }
            /^[[:space:]]*lazy_alias[[:space:]]+[a-zA-Z_][a-zA-Z0-9_-]*([[:space:]]|$)/ {
                name = $2
                emit_doc(name)
                next
            }
            /^[[:space:]]*(function[[:space:]]+)?[a-zA-Z_][a-zA-Z0-9_-]*[[:space:]]*\(\)/ {
                line = $0
                sub(/^[[:space:]]*(function[[:space:]]+)?/, "", line)
                sub(/[[:space:]]*\(\).*$/, "", line)
                emit_doc(line)
                next
            }
            /^[[:space:]]*function[[:space:]]+[a-zA-Z_][a-zA-Z0-9_-]*[[:space:]]*\{/ {
                name = $2
                sub(/\{.*$/, "", name)
                emit_doc(name)
                next
            }
            { buf = "" }
        ' "${unique_files[@]}"
    )
}

_lazy_help_get_doc() {
    local cmd="$1"
    if [[ -n "${_LAZY_CMD_DOC[$cmd]:-}" ]]; then
        printf '%s' "${_LAZY_CMD_DOC[$cmd]}"
    elif [[ -n "${_LAZY_HELP_FILE_DOCS[$cmd]:-}" ]]; then
        printf '%s' "${_LAZY_HELP_FILE_DOCS[$cmd]}"
    fi
}

_lazy_help_summary() {
    local cmd="$1"
    local doc
    doc="$(_lazy_help_get_doc "$cmd")"
    if [[ -n "$doc" ]]; then
        printf '%s' "${doc%%$'\n'*}"
    elif [[ -n "${_LAZY_CMD_EXPANSION[$cmd]:-}" ]]; then
        printf 'Expands to: %s' "${_LAZY_CMD_EXPANSION[$cmd]}"
    else
        printf 'Bash function'
    fi
}

_lazy_help_short_source() {
    local src="${1:-}"
    if [[ -n "$src" && -n "${LAZY_BASHRC_DIR:-}" && "$src" == "${LAZY_BASHRC_DIR}/"* ]]; then
        printf '%s' "${src#"${LAZY_BASHRC_DIR}/"}"
    else
        printf '%s' "$src"
    fi
}

_lazy_help_render_cmd() {
    local cmd="$1"
    local color_flag="${2:-}"
    if [[ -z "$color_flag" ]]; then
        _lazy_help_use_color && color_flag=1 || color_flag=0
    fi

    local c_frame="" c_title="" c_cat="" c_key="" c_val="" c_dim="" c_reset=""
    if (( color_flag )); then
        c_frame="$LAZY_COLOR_GRAY"
        c_title="$LAZY_COLOR_CYAN"
        c_cat="$LAZY_COLOR_MAGENTA"
        c_key="$LAZY_COLOR_BLUE"
        c_val="$LAZY_COLOR_GREEN"
        c_dim="$LAZY_COLOR_GRAY"
        c_reset="$LAZY_COLOR_RESET"
    fi

    local cat="${_LAZY_CMD_CATEGORY[$cmd]:-uncategorized}"
    local src
    src="$(_lazy_help_short_source "${_LAZY_CMD_SOURCE[$cmd]:-}")"
    local exp="${_LAZY_CMD_EXPANSION[$cmd]:-}"
    local doc
    doc="$(_lazy_help_get_doc "$cmd")"

    printf '%s╭─ %s%s%s  %s(%s)%s\n' "$c_frame" "$c_title" "$cmd" "$c_reset" "$c_cat" "$cat" "$c_reset"
    if [[ -n "$doc" ]]; then
        local first=1 line
        while IFS= read -r line; do
            if (( first )); then
                printf '%s│ %sDocs:%s       %s\n' "$c_frame" "$c_key" "$c_reset" "$line"
                first=0
            else
                printf '%s│ %s            %s\n' "$c_frame" "$c_reset" "$line"
            fi
        done <<< "$doc"
    fi
    if [[ -n "$exp" ]]; then
        printf '%s│ %sExpands to:%s %s%s%s\n' "$c_frame" "$c_key" "$c_reset" "$c_val" "$exp" "$c_reset"
    fi
    if [[ -n "$src" ]]; then
        printf '%s│ %sSource:%s     %s\n' "$c_frame" "$c_key" "$c_reset" "$src"
    fi

    if declare -F "$cmd" >/dev/null 2>&1; then
        printf '%s├─ %sDefinition:%s\n' "$c_frame" "$c_key" "$c_reset"
        local def_line
        while IFS= read -r def_line; do
            printf '%s│%s   %s%s%s\n' "$c_frame" "$c_reset" "$c_dim" "$def_line" "$c_reset"
        done < <(declare -f "$cmd")
    fi
    printf '%s╰─%s\n' "$c_frame" "$c_reset"
}

_lazy_help_cmds_for_category() {
    local target_cat="$1"
    local cmd
    local -a cmds=()
    for cmd in "${!_LAZY_CMD_CATEGORY[@]}"; do
        if [[ "$target_cat" == "all commands" || "${_LAZY_CMD_CATEGORY[$cmd]}" == "$target_cat" ]]; then
            cmds+=("$cmd")
        fi
    done
    (( ${#cmds[@]} )) && printf '%s\n' "${cmds[@]}" | LC_ALL=C sort
}

_lazy_help_resolve_category() {
    local query="$1"
    [[ "$query" == "all" || "$query" == "all commands" ]] && { printf 'all commands'; return 0; }
    local cat
    for cat in "${_LAZY_CATEGORIES[@]}"; do
        if [[ "$cat" == "$query" || "$cat" == "${query} commands" ]]; then
            printf '%s' "$cat"
            return 0
        fi
    done
    return 1
}

_lazy_help_fzf_ge() {
    local req_maj="$1" req_min="$2"
    local ver
    ver="$(fzf --version </dev/null 2>/dev/null)" || return 1
    ver="${ver%% *}"
    local maj min _rest
    IFS=. read -r maj min _rest <<< "$ver"
    [[ "$maj" =~ ^[0-9]+$ && "$min" =~ ^[0-9]+$ ]] || return 1
    (( maj > req_maj || (maj == req_maj && min >= req_min) ))
}

_lazy_help_browse() {
    command -v fzf >/dev/null 2>&1 || {
        printf 'lazy-help: fzf is required for interactive navigation (install with: sai fzf), or pass a command name: lazy-help <command>\n' >&2
        return 1
    }

    local fzf_modern=0
    _lazy_help_fzf_ge 0 45 && fzf_modern=1
    local fzf_bspace_eof=0
    _lazy_help_fzf_ge 0 18 && fzf_bspace_eof=1

    local active_cat="${1:-}"
    local -A _LAZY_HELP_FILE_DOCS=()
    _lazy_help_load_file_docs "${_LAZY_CMD_SOURCE[@]}"

    local tmp_dir
    tmp_dir="$(mktemp -d)" || return 1
    mkdir -p "${tmp_dir}/cats" "${tmp_dir}/cmds"

    local preview_color=0
    [[ -z "${NO_COLOR:-}" && "${LAZY_COLOR:-auto}" != "never" ]] && preview_color=1

    local cmd
    for cmd in "${!_LAZY_CMD_CATEGORY[@]}"; do
        _lazy_help_render_cmd "$cmd" "$preview_color" > "${tmp_dir}/cmds/${cmd}.txt"
    done

    local -a all_cats=("all commands" "${_LAZY_CATEGORIES[@]}")
    local -a cat_lines=()
    local -A cat_by_idx=()
    local idx=0 cat c_cnt line
    for cat in "${all_cats[@]}"; do
        local -a cat_cmds=()
        mapfile -t cat_cmds < <(_lazy_help_cmds_for_category "$cat")
        c_cnt="${#cat_cmds[@]}"
        (( c_cnt > 0 )) || continue

        cat_by_idx["$idx"]="$cat"
        printf -v line '%s\t%-28s (%d)' "$idx" "$cat" "$c_cnt"
        cat_lines+=("$line")

        {
            printf '%s (%d commands)\n\n' "$cat" "$c_cnt"
            for cmd in "${cat_cmds[@]}"; do
                printf '  %-18s %s\n' "$cmd" "$(_lazy_help_summary "$cmd")"
            done
        } > "${tmp_dir}/cats/${idx}.txt"
        idx=$(( idx + 1 ))
    done

    local rc=0 sel selected_cmd key
    while true; do
        if [[ -z "$active_cat" ]]; then
            sel="$(
                printf '%s\n' "${cat_lines[@]}" | fzf \
                    --delimiter=$'\t' \
                    --with-nth=2 \
                    --height=70% \
                    --reverse \
                    --border \
                    --prompt='lazy-help › ' \
                    --header='Select a category (Enter: open · Esc/Ctrl-C: quit)' \
                    --preview="cat '${tmp_dir}/cats/'{1}'.txt'" \
                    --preview-window='right:55%:wrap' \
                    --ansi
            )" || { rc=0; break; }
            active_cat="${cat_by_idx[${sel%%$'\t'*}]:-}"
            [[ -n "$active_cat" ]] || break
        fi

        while true; do
            local -a cmds_in_cat=() cmd_lines=()
            mapfile -t cmds_in_cat < <(_lazy_help_cmds_for_category "$active_cat")
            for cmd in "${cmds_in_cat[@]}"; do
                printf -v line '%s\t%-18s %s' "$cmd" "$cmd" "$(_lazy_help_summary "$cmd")"
                cmd_lines+=("$line")
            done

            if (( fzf_modern )); then
                sel="$(
                    printf '%s\n' "${cmd_lines[@]}" | fzf \
                        --delimiter=$'\t' \
                        --with-nth=2 \
                        --height=70% \
                        --reverse \
                        --border \
                        --prompt="${active_cat} › " \
                        --header='Enter: read docs · Backspace (empty)/Esc/Left: categories · Ctrl-C: quit' \
                        --bind='bspace:transform:[ -z {q} ] && echo "become(echo __BACK__)" || echo "backward-delete-char"' \
                        --bind='esc:become(echo __BACK__),left:become(echo __BACK__)' \
                        --preview="cat '${tmp_dir}/cmds/'{1}'.txt'" \
                        --preview-window='right:60%:wrap' \
                        --ansi
                )"
                rc=$?
                if (( rc != 0 )) || [[ -z "$sel" ]]; then
                    rm -rf "$tmp_dir"
                    return 0
                fi
            else
                local -a legacy_binds=()
                (( fzf_bspace_eof )) && legacy_binds+=(--bind='bspace:backward-delete-char/eof')
                local raw_out expect_key
                raw_out="$(
                    printf '%s\n' "${cmd_lines[@]}" | fzf \
                        --delimiter=$'\t' \
                        --with-nth=2 \
                        --height=70% \
                        --reverse \
                        --border \
                        --expect=esc,left \
                        --prompt="${active_cat} › " \
                        --header='Enter: read docs · Backspace (empty)/Esc/Left: categories' \
                        "${legacy_binds[@]}" \
                        --preview="cat '${tmp_dir}/cmds/'{1}'.txt'" \
                        --preview-window='right:60%:wrap' \
                        --ansi
                )"
                rc=$?
                if (( rc != 0 )); then
                    sel="__BACK__"
                else
                    expect_key="${raw_out%%$'\n'*}"
                    if [[ "$expect_key" == "esc" || "$expect_key" == "left" ]]; then
                        sel="__BACK__"
                    elif [[ "$raw_out" == *$'\n'* ]]; then
                        sel="${raw_out#*$'\n'}"
                    else
                        sel="$raw_out"
                    fi
                fi
            fi

            if [[ "$sel" == "__BACK__" ]]; then
                active_cat=""
                break
            fi

            selected_cmd="${sel%%$'\t'*}"
            [[ -n "$selected_cmd" ]] || continue

            if [[ -t 0 && -t 1 ]]; then
                printf '\033[2J\033[H'
                _lazy_help_render_cmd "$selected_cmd" "$preview_color"
                printf '\n[Backspace/Esc/Enter] back to %s · [q] quit ' "$active_cat" >&2
                IFS= read -rsn1 key || true
                if [[ "$key" == $'\x1b' ]]; then
                    read -rsn2 -t 0.02 _ || true
                fi
                printf '\n' >&2
                if [[ "$key" == "q" || "$key" == "Q" ]]; then
                    rm -rf "$tmp_dir"
                    return 0
                fi
            else
                _lazy_help_render_cmd "$selected_cmd"
                rm -rf "$tmp_dir"
                return 0
            fi
        done
    done

    rm -rf "$tmp_dir"
    return "$rc"
}

# Browse lazy-bashrc commands by category with fzf, or show help for a specific command.
lazy-help() {
    if [[ $# -eq 0 ]]; then
        _lazy_help_browse
        return $?
    fi

    local target="$*"
    if [[ -n "${_LAZY_CMD_CATEGORY[$target]:-}" || -n "${_LAZY_FUNCTIONS[$target]:-}" ]]; then
        local -A _LAZY_HELP_FILE_DOCS=()
        _lazy_help_load_file_docs "${_LAZY_CMD_SOURCE[$target]:-}"
        _lazy_help_render_cmd "$target"
        return 0
    fi

    local cat
    if cat="$(_lazy_help_resolve_category "$target")"; then
        _lazy_help_browse "$cat"
        return $?
    fi

    printf 'lazy-help: unknown command or category: %s\n' "$target" >&2
    return 1
}

lazy_doc lazy-help "Browse lazy-bashrc commands interactively with fzf, or run 'lazy-help <cmd>' for direct help."
_lazy_record_cmd_meta lazy-help "${BASH_SOURCE[0]}" "core commands"

for _lazy_help_alias in lhelp lhlp mn; do
    _lazy_record_cmd_meta "$_lazy_help_alias" "${BASH_SOURCE[0]}" "core commands"
    lazy_alias "$_lazy_help_alias" lazy-help
    lazy_doc "$_lazy_help_alias" "Browse lazy-bashrc commands interactively (alias for lazy-help)."
done
unset _lazy_help_alias
