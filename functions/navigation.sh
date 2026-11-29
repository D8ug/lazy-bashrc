# Navigation shortcuts using config.env (LAZY_WORK_DIR)

# Change directory into a project under LAZY_WORK_DIR.
cd-work() {
    lazy_run cd "${LAZY_WORK_DIR}/${1:-}"
}
lazy_register cd-work

# Change directory to the lazy-bashrc repository.
cb() {
    if [[ -n "${LAZY_WORK_DIR:-}" && -d "${LAZY_WORK_DIR}/lazy-bashrc" ]]; then
        lazy_run cd-work lazy-bashrc
    else
        lazy_run cd "${LAZY_BASHRC_DIR}"
    fi
}
lazy_register cb

# Directory-up shortcuts: c -> cd .., cc -> cd ../.., cccc -> cd ../../../.., etc.
_lazy_c_name="c"
_lazy_c_path=".."
for (( _lazy_i = 1; _lazy_i <= ${LAZY_MAX_CD_UP:-16}; _lazy_i++ )); do
    lazy_alias "$_lazy_c_name" cd "$_lazy_c_path"
    _lazy_c_name+="c"
    _lazy_c_path+="/.."
done
unset _lazy_c_name _lazy_c_path _lazy_i

# Switch back to the previous working directory.
lazy_alias b cd -

# Create a directory and change into it.
mcdir() {
    if [[ $# -lt 1 ]]; then
        printf 'Usage: mcdir <dir>\n' >&2
        return 2
    fi
    lazy_run mkdir -p "$1" && lazy_run cd "$1"
}
lazy_register mcdir

# Change into a directory and list its contents.
cd_and_ls() {
    if [[ $# -eq 0 ]]; then
        lazy_run cd && lazy_run ls
    else
        lazy_run cd "$1" && lazy_run ls
    fi
}
lazy_register cd_and_ls
lazy_alias cnl cd_and_ls

# Fuzzy cd into a subdirectory under the current working directory using fzf.
fuzzy_cd() {
    command -v fzf >/dev/null 2>&1 || { printf 'fuzzy_cd: fzf is required (install with: sai fzf)\n' >&2; return 1; }
    local -a fzf_opts=(--height 40% --reverse --prompt="dir> ")
    (( $# )) && fzf_opts+=(--query "$*" --select-1 --exit-0)
    local target
    target="$(find . -mindepth 1 \( -name .git -prune \) -o -type d -print | sed 's|^\./||' | sort | fzf "${fzf_opts[@]}")" || return 1
    [[ -n "$target" ]] && lazy_run cd "$target"
}
lazy_register fuzzy_cd
lazy_alias fcd fuzzy_cd
