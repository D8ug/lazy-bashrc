# C compilation, execution, and template helpers

_lazy_compc() {
    local -a flags=()
    while [[ $# -gt 0 && "$1" != "--" ]]; do
        flags+=("$1")
        shift
    done
    [[ "${1:-}" == "--" ]] && shift

    if [[ $# -eq 0 ]]; then
        printf 'Usage: %s <file.c...>\n' "${FUNCNAME[1]}" >&2
        return 2
    fi

    lazy_run gcc "${flags[@]}" -o ./mybin "$@" && lazy_run chmod 755 ./mybin
}

compc()  { _lazy_compc -Werror -Wall -- "$@"; }
compcd() { _lazy_compc -- "$@"; }
lazy_register compc compcd
lazy_doc compc "Compile C files with gcc -Werror -Wall -o ./mybin and chmod 755."
lazy_doc compcd "Compile C files with gcc -o ./mybin (without -Werror -Wall) and chmod 755."

runc()  { lazy_run compc "$@" && lazy_run ./mybin; }
srunc() { lazy_run compc "$@" && lazy_run sudo ./mybin; }
runcd() { lazy_run compcd "$@" && lazy_run ./mybin; }
lazy_register runc srunc runcd
lazy_doc runc "Compile with compc and execute ./mybin."
lazy_doc srunc "Compile with compc and execute sudo ./mybin."
lazy_doc runcd "Compile with compcd and execute ./mybin."

# Create <name>.c with a formatted main() skeleton (if missing) and open in vim.
vimc() {
    if [[ $# -lt 1 ]]; then
        printf 'Usage: vimc <name>\n' >&2
        return 2
    fi

    local file="${1%.c}.c"
    if [[ ! -e "$file" ]]; then
        if [[ "${LAZY_DRY_RUN:-0}" == "1" ]]; then
            _lazy_print_cmd create "$file"
        else
            cat > "$file" <<'EOF'
#include <stdio.h>

int main(int argc, char *argv[])
{
    return 0;
}
EOF
        fi
    fi
    lazy_run vim "$file"
}
lazy_register vimc
