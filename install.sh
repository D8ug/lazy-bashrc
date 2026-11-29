#!/usr/bin/env bash
# Installer for lazy-bashrc.
# Run `source ./install.sh` to install and immediately reload ~/.bashrc in your current shell,
# or `./install.sh` to install in a subshell.

_lazy_install_main() {
    local is_sourced="$1"
    shift

    local script_dir
    script_dir="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    local init_file="${script_dir}/init.sh"
    local marker_start="# >>> lazy-bashrc >>>"
    local marker_end="# <<< lazy-bashrc <<<"

    local user_bashrc=""
    local root_bashrc="/root/.bashrc"
    local do_user=1
    local do_root=0
    local do_deps=1
    local uninstall=0
    [[ $EUID -eq 0 ]] && do_root=1

    _lazy_install_usage() {
        cat <<'EOF'
Usage: source ./install.sh [OPTIONS]   (installs and reloads ~/.bashrc in current shell)
   or: ./install.sh [OPTIONS]

Install or uninstall lazy-bashrc in ~/.bashrc (and optionally /root/.bashrc).
When /root/.bashrc is not targeted, warns in red if root does not have lazy-bashrc
installed and prints the command to install it.

Options:
  --user-only             Only target the user's bashrc (skip root bashrc)
  --root-only             Only target root bashrc (/root/.bashrc)
  --with-root, -y, --yes  Install/uninstall for root bashrc too
  --user-bashrc <path>    Custom path for user bashrc (default: ~/.bashrc)
  --root-bashrc <path>    Custom path for root bashrc (default: /root/.bashrc)
  --skip-deps             Skip installing missing dependencies (e.g. fzf)
  --uninstall             Remove the lazy-bashrc block from target bashrc files
  -h, --help              Show this help message
EOF
    }

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --user-only)
                do_root=0
                shift
                ;;
            --root-only)
                do_user=0
                do_root=1
                shift
                ;;
            --with-root|-y|--yes)
                do_root=1
                shift
                ;;
            --user-bashrc)
                user_bashrc="${2:-}"
                [[ -n "$user_bashrc" ]] || { echo "Missing value for --user-bashrc" >&2; return 2; }
                shift 2
                ;;
            --root-bashrc)
                root_bashrc="${2:-}"
                [[ -n "$root_bashrc" ]] || { echo "Missing value for --root-bashrc" >&2; return 2; }
                shift 2
                ;;
            --skip-deps)
                do_deps=0
                shift
                ;;
            --uninstall)
                uninstall=1
                shift
                ;;
            -h|--help)
                _lazy_install_usage
                return 0
                ;;
            *)
                echo "Unknown option: $1" >&2
                _lazy_install_usage >&2
                return 2
                ;;
        esac
    done

    if [[ -z "$user_bashrc" ]]; then
        if [[ $EUID -eq 0 && -n "${SUDO_USER:-}" ]]; then
            local invoking_home
            invoking_home="$(getent passwd "$SUDO_USER" | cut -d: -f6 || true)"
            user_bashrc="${invoking_home:-$HOME}/.bashrc"
        else
            user_bashrc="${HOME}/.bashrc"
        fi
    fi

    # Load core helpers so `log_red` is available even on a fresh install.
    if ! declare -F log_red >/dev/null 2>&1 && [[ -f "${script_dir}/lib/core.sh" ]]; then
        # shellcheck source=lib/core.sh
        source "${script_dir}/lib/core.sh"
    fi

    # Run a bash script as root: directly if EUID==0, else via sudo (with password
    # prompt via `sudo -v` if needed), else falling back to `su -c` (root password).
    _lazy_exec_as_root() {
        local cmd="$1"
        if [[ $EUID -eq 0 ]]; then
            bash -c "$cmd"
            return $?
        fi

        if command -v sudo >/dev/null 2>&1; then
            if sudo -n true 2>/dev/null || sudo -v; then
                sudo bash -c "$cmd"
                return $?
            fi
        fi

        if command -v su >/dev/null 2>&1; then
            echo "Authenticating with su (root password)..." >&2
            su -c "$cmd"
            return $?
        fi

        echo "Cannot run as root: neither sudo nor su succeeded." >&2
        return 1
    }

    _lazy_is_writable_target() {
        local target="$1"
        local target_dir
        target_dir="$(dirname "$target")"
        if [[ -e "$target" ]]; then
            [[ -w "$target" ]]
        else
            [[ -w "$target_dir" ]]
        fi
    }

    _lazy_install_to_file() {
        local target="$1"
        local target_dir
        target_dir="$(dirname "$target")"

        local block
        block="$(cat <<EOF

${marker_start}
if [ -f "${init_file}" ]; then
    . "${init_file}"
fi
${marker_end}
EOF
)"

        if _lazy_is_writable_target "$target"; then
            mkdir -p "$target_dir" || return 1
            if [[ -f "$target" ]] && grep -qF "$marker_start" "$target"; then
                echo "Already installed in $target"
                return 0
            fi
            printf '%s\n' "$block" >> "$target"
            echo "Installed lazy-bashrc hook into $target"
            return 0
        fi

        local q_target q_dir q_start q_block
        printf -v q_target '%q' "$target"
        printf -v q_dir '%q' "$target_dir"
        printf -v q_start '%q' "$marker_start"
        printf -v q_block '%q' "$block"

        local root_script
        root_script="mkdir -p ${q_dir} || exit 1
if [ -f ${q_target} ] && grep -qF ${q_start} ${q_target}; then
    printf 'Already installed in %s\n' ${q_target}
else
    printf '%s\n' ${q_block} >> ${q_target}
    printf 'Installed lazy-bashrc hook into %s\n' ${q_target}
fi"
        _lazy_exec_as_root "$root_script"
    }

    _lazy_uninstall_from_file() {
        local target="$1"

        if _lazy_is_writable_target "$target" && [[ ! -e "$target" || -r "$target" ]]; then
            if [[ ! -f "$target" ]]; then
                echo "Skipped $target (does not exist)"
                return 0
            fi
            if ! grep -qF "$marker_start" "$target"; then
                echo "Not installed in $target"
                return 0
            fi
            local tmp
            tmp="$(mktemp)"
            awk -v start="$marker_start" -v end="$marker_end" '
                $0 == start { skip = 1; next }
                $0 == end   { skip = 0; next }
                !skip       { print }
            ' "$target" > "$tmp"
            cp "$tmp" "$target"
            rm -f "$tmp"
            echo "Removed lazy-bashrc hook from $target"
            return 0
        fi

        local q_target q_start q_end
        printf -v q_target '%q' "$target"
        printf -v q_start '%q' "$marker_start"
        printf -v q_end '%q' "$marker_end"

        local root_script
        root_script="if [ ! -f ${q_target} ]; then
    printf 'Skipped %s (does not exist)\n' ${q_target}
elif ! grep -qF ${q_start} ${q_target}; then
    printf 'Not installed in %s\n' ${q_target}
else
    tmp=\$(mktemp) && awk -v start=${q_start} -v end=${q_end} '
        \$0 == start { skip = 1; next }
        \$0 == end   { skip = 0; next }
        !skip       { print }
    ' ${q_target} > \"\$tmp\" && cp \"\$tmp\" ${q_target} && rm -f \"\$tmp\"
    printf 'Removed lazy-bashrc hook from %s\n' ${q_target}
fi"
        _lazy_exec_as_root "$root_script"
    }

    _lazy_ensure_config_env() {
        local env_file="${script_dir}/config.env"
        local example_file="${script_dir}/config.env.example"
        if [[ ! -f "$env_file" && -f "$example_file" ]]; then
            cp "$example_file" "$env_file"
            chmod 644 "$env_file"
            echo "Created ${env_file} from config.env.example"
        fi
    }

    _lazy_ensure_fzf() {
        if command -v fzf >/dev/null 2>&1; then
            return 0
        fi

        echo "fzf not found; installing fzf..."
        if command -v apt-get >/dev/null 2>&1; then
            _lazy_exec_as_root "apt-get update && apt-get install -y fzf"
        elif command -v dnf >/dev/null 2>&1; then
            _lazy_exec_as_root "dnf install -y fzf"
        elif command -v pacman >/dev/null 2>&1; then
            _lazy_exec_as_root "pacman -S --noconfirm fzf"
        elif command -v brew >/dev/null 2>&1; then
            brew install fzf
        else
            echo "Unable to install fzf automatically: no supported package manager found." >&2
            return 1
        fi
    }

    _lazy_check_root_status() {
        local target="$1"
        local status="unknown"

        if [[ -r "$target" ]]; then
            grep -qF "$marker_start" "$target" && status="installed" || status="missing"
        elif [[ ! -e "$target" && -r "$(dirname "$target")" ]]; then
            status="missing"
        elif command -v sudo >/dev/null 2>&1 && sudo -n test -e "$target" 2>/dev/null; then
            if sudo -n grep -qF "$marker_start" "$target" 2>/dev/null; then
                status="installed"
            else
                status="missing"
            fi
        elif command -v sudo >/dev/null 2>&1 && sudo -n test -d "$(dirname "$target")" 2>/dev/null; then
            status="missing"
        fi

        case "$status" in
            installed)
                return 0
                ;;
            missing)
                log_red "lazy-bashrc is not installed for root (${target})."
                log_red "To install for root, run: sudo ${script_dir}/install.sh --root-only"
                ;;
            unknown)
                log_red "Could not check ${target} without root permissions."
                log_red "If root does not have lazy-bashrc loaded, run: sudo ${script_dir}/install.sh --root-only"
                ;;
        esac
    }

    local -a targets=()
    if (( do_user )); then
        targets+=("$user_bashrc")
    fi
    if (( do_root )) && [[ "$root_bashrc" != "$user_bashrc" || $do_user -eq 0 ]]; then
        targets+=("$root_bashrc")
    fi

    local target
    if (( uninstall )); then
        for target in "${targets[@]}"; do
            _lazy_uninstall_from_file "$target" || return 1
        done
    else
        if (( do_deps )); then
            _lazy_ensure_fzf || return 1
        fi
        _lazy_ensure_config_env || return 1
        for target in "${targets[@]}"; do
            _lazy_install_to_file "$target" || return 1
        done

        if (( do_user )) && [[ -f "$user_bashrc" ]]; then
            if (( is_sourced )); then
                # shellcheck source=/dev/null
                source "$user_bashrc"
                echo "Sourced $user_bashrc in current shell"
            else
                echo "Run 'source ${user_bashrc}' (or 'source ./install.sh' next time) to load lazy-bashrc in your current shell."
            fi
        fi

        if (( ! do_root )) && [[ "$root_bashrc" != "$user_bashrc" ]]; then
            _lazy_check_root_status "$root_bashrc"
        fi
    fi
}

_lazy_install_is_sourced=0
if [[ "${BASH_SOURCE[0]}" != "$0" ]]; then
    _lazy_install_is_sourced=1
else
    set -euo pipefail
fi

_lazy_install_rc=0
_lazy_install_main "$_lazy_install_is_sourced" "$@" || _lazy_install_rc=$?

unset -f _lazy_install_main _lazy_install_usage _lazy_exec_as_root \
    _lazy_is_writable_target _lazy_install_to_file _lazy_uninstall_from_file \
    _lazy_ensure_config_env _lazy_ensure_fzf _lazy_check_root_status 2>/dev/null || true

if (( _lazy_install_is_sourced )); then
    eval "unset _lazy_install_is_sourced _lazy_install_rc; return ${_lazy_install_rc}"
else
    exit "$_lazy_install_rc"
fi
