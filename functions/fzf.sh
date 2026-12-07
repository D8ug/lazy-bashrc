# Enable fzf Ctrl+R command history search (and fzf key bindings) in interactive shells.

if [[ $- == *i* ]] && command -v fzf >/dev/null 2>&1; then
    _lazy_fzf_init="$(fzf --bash </dev/null 2>/dev/null || true)"
    if [[ "$_lazy_fzf_init" == *__fzf_history__* ]]; then
        eval "$_lazy_fzf_init"
    elif [[ -r /usr/share/doc/fzf/examples/key-bindings.bash ]]; then
        # shellcheck source=/dev/null
        source /usr/share/doc/fzf/examples/key-bindings.bash
    fi
    unset _lazy_fzf_init
fi
