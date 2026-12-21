# Git shortcuts and composable workflow functions

lazy_alias gco git checkout
lazy_alias gs git status
lazy_alias gb git branch --show-current
lazy_alias g gb
lazy_doc gb "Show the current git branch."
lazy_doc g "Show the current git branch (shorthand for gb)."
lazy_alias gcod gco develop
lazy_alias gd git diff
lazy_alias gds gd --staged
lazy_alias gdd gd develop
lazy_doc gdd "Show git diff against develop."
lazy_alias gl git log --oneline --graph --decorate
lazy_alias gpl git pull
lazy_alias gcl git clone --recursive
lazy_doc gcl "Clone a git repository recursively including submodules."
lazy_alias gcmm git commit --amend
lazy_alias gcp git cherry-pick
lazy_alias grbs git rebase -i
lazy_alias grbsd grbs develop
lazy_alias gth command gh
lazy_alias gh git stash
lazy_alias ghp gh pop
lazy_alias gsmur git submodule update --recursive
lazy_doc gsmur "Recursively update git submodules to their recorded commits."

# Check out, diff against, or rebase onto the configured main branch (LAZY_MAIN_BRANCH, default: main).
unalias gcom gdm grbsm 2>/dev/null || true
gcom() {
    lazy_run gco "${LAZY_MAIN_BRANCH:-main}" "$@"
}
gdm() {
    lazy_run gd "${LAZY_MAIN_BRANCH:-main}" "$@"
}
grbsm() {
    lazy_run grbs "${LAZY_MAIN_BRANCH:-main}" "$@"
}
lazy_register gcom gdm grbsm
lazy_doc gcom "Check out the configured main branch (LAZY_MAIN_BRANCH, default: main)."
lazy_doc gdm "Show git diff against the configured main branch (LAZY_MAIN_BRANCH, default: main)."
lazy_doc grbsm "Interactive rebase onto the configured main branch (LAZY_MAIN_BRANCH, default: main)."

# Create and check out a new branch; prompts if no name is given.
gcob() {
    lazy_prompt "branch name" "$@" && lazy_run gco -b "$_LAZY_PROMPT_VAL"
}

# Commit staged changes with an optional message; prompts if no message is given.
gcm() {
    lazy_prompt "commit message" "$@" && lazy_run git commit -m "$_LAZY_PROMPT_VAL"
}
lazy_register gcob gcm

# Fuzzy branch checkout using fzf.
fgco() {
    command -v fzf >/dev/null 2>&1 || { printf 'fgco: fzf is required (install with: sai fzf)\n' >&2; return 1; }
    local -a fzf_opts=(--height 40% --reverse --prompt="branch> ")
    (( $# )) && fzf_opts+=(--query "$*" --select-1 --exit-0)
    local branch
    branch="$(git branch -a --format='%(refname:short)' | awk '!/\/HEAD$/ { sub(/^origin\//, ""); if (!seen[$0]++) print }' | fzf "${fzf_opts[@]}")" || return 1
    [[ -n "$branch" ]] && lazy_run gco "$branch"
}
lazy_register fgco

_lazy_gps() {
    local branch
    branch="$(git branch --show-current 2>/dev/null)" && [[ -n "$branch" ]] || return 1
    lazy_run git push "$@" origin "$branch"
}

gps()    { _lazy_gps "$@"; }
gpsf()   { _lazy_gps --force-with-lease "$@"; }
gpsfff() { _lazy_gps --force "$@"; }
lazy_register gps gpsf gpsfff
lazy_doc gps "Push the current branch to origin."
lazy_doc gpsf "Force-push the current branch to origin with --force-with-lease."
lazy_doc gpsfff "Force-push the current branch to origin with --force."

# Show status via gs, then stage only tracked files with unstaged modifications.
gam() {
    lazy_run gs || return 1
    local -a files=()
    mapfile -d '' -t files < <(git status --porcelain -z | awk -v RS='\0' -v ORS='\0' '
        substr($0,2,1) == "M" { print substr($0,4) }
        substr($0,1,1) ~ /^[RC]$/ { getline _ }
    ')
    (( ${#files[@]} )) || return 0
    local top
    top="$(git rev-parse --show-toplevel)"
    if [[ "$PWD" == "$top" ]]; then
        lazy_run git add -- "${files[@]}"
    else
        lazy_run git -C "$top" add -- "${files[@]}"
    fi
}
lazy_register gam

# Add modified files, amend commit, and safely force-push current branch.
gacmmnp() {
    lazy_run gam && lazy_run gcmm "$@" && lazy_run gpsf
}
lazy_register gacmmnp
