#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

PASS_COUNT=0
FAIL_COUNT=0

assert_eq() {
    local expected="$1"
    local actual="$2"
    local label="$3"
    if [[ "$expected" == "$actual" ]]; then
        PASS_COUNT=$(( PASS_COUNT + 1 ))
    else
        FAIL_COUNT=$(( FAIL_COUNT + 1 ))
        printf 'FAIL [%s]:\n  expected: %q\n  actual:   %q\n' "$label" "$expected" "$actual" >&2
    fi
}

assert_contains() {
    local haystack="$1"
    local needle="$2"
    local label="$3"
    if [[ "$haystack" == *"$needle"* ]]; then
        PASS_COUNT=$(( PASS_COUNT + 1 ))
    else
        FAIL_COUNT=$(( FAIL_COUNT + 1 ))
        printf 'FAIL [%s]: expected to contain %q, got:\n%s\n' "$label" "$needle" "$haystack" >&2
    fi
}

assert_not_contains() {
    local haystack="$1"
    local needle="$2"
    local label="$3"
    if [[ "$haystack" != *"$needle"* ]]; then
        PASS_COUNT=$(( PASS_COUNT + 1 ))
    else
        FAIL_COUNT=$(( FAIL_COUNT + 1 ))
        printf 'FAIL [%s]: expected NOT to contain %q, got:\n%s\n' "$label" "$needle" "$haystack" >&2
    fi
}

# Create mock binaries in TMP_DIR/bin to verify commands are called or skipped.
mkdir -p "${TMP_DIR}/bin"
MOCK_LOG="${TMP_DIR}/mock_calls.log"

cat > "${TMP_DIR}/bin/sudo" <<EOF
#!/usr/bin/env bash
printf 'sudo %s\n' "\$*" >> "${MOCK_LOG}"
printf 'MOCK_SUDO_OUT:%s\n' "\$*"
EOF

cat > "${TMP_DIR}/bin/git" <<EOF
#!/usr/bin/env bash
printf 'git %s\n' "\$*" >> "${MOCK_LOG}"
printf 'MOCK_GIT_OUT:%s\n' "\$*"
EOF

chmod +x "${TMP_DIR}/bin/sudo" "${TMP_DIR}/bin/git"

# 1. Syntax check all shell files
bash -n \
    "${REPO_DIR}/init.sh" \
    "${REPO_DIR}/install.sh" \
    "${REPO_DIR}/refresh.sh" \
    "${REPO_DIR}/lib/core.sh" \
    "${REPO_DIR}/aliases/ai.sh" \
    "${REPO_DIR}/aliases/apt.sh" \
    "${REPO_DIR}/aliases/git.sh" \
    "${REPO_DIR}/aliases/system.sh" \
    "${REPO_DIR}/functions/c_dev.sh" \
    "${REPO_DIR}/functions/examples.sh" \
    "${REPO_DIR}/functions/fzf.sh" \
    "${REPO_DIR}/functions/help.sh" \
    "${REPO_DIR}/functions/navigation.sh" \
    "${REPO_DIR}/functions/prompt.sh" \
    "${REPO_DIR}/functions/refresh.sh" \
    "${REPO_DIR}/functions/system.sh" \
    "${REPO_DIR}/tests/test_lazy_bashrc.sh"
PASS_COUNT=$(( PASS_COUNT + 1 ))

# 2. Test baseline loading, nullglob preservation, and pre-existing alias override
out="$(
    bash -c "
        shopt -u nullglob extdebug
        alias sai='echo old_alias'
        source '${REPO_DIR}/init.sh'
        shopt -q nullglob && echo 'NULLGLOB_LEAK' || echo 'NULLGLOB_OK'
        shopt -q extdebug && echo 'EXTDEBUG_LEAK' || echo 'EXTDEBUG_OK'
        declare -F sai >/dev/null && echo 'SAI_FN_OK'
        declare -F gco >/dev/null && echo 'GCO_FN_OK'
        declare -F dr  >/dev/null && echo 'DR_FN_OK'
        echo \"WORK=\${LAZY_WORK_DIR}\"
        echo \"MAIN_BRANCH=\${LAZY_MAIN_BRANCH}\"
        bash -c 'echo \"EXPORTED_MAIN_BRANCH=\${LAZY_MAIN_BRANCH}\"'
    "
)"
assert_contains "$out" "NULLGLOB_OK" "nullglob restored after init.sh"
assert_contains "$out" "EXTDEBUG_OK" "extdebug restored after init.sh"
assert_contains "$out" "SAI_FN_OK" "sai function defined"
assert_contains "$out" "GCO_FN_OK" "gco function defined"
assert_contains "$out" "DR_FN_OK" "dr function defined"
assert_contains "$out" "WORK=/opt/git" "LAZY_WORK_DIR default loaded"
assert_contains "$out" "MAIN_BRANCH=main" "LAZY_MAIN_BRANCH default loaded"
assert_contains "$out" "EXPORTED_MAIN_BRANCH=main" "LAZY_MAIN_BRANCH is exported to subshells"

# 3. Test live execution of sai & gco: stdout vs stderr trace & mock execution
: > "$MOCK_LOG"
stdout_file="${TMP_DIR}/stdout.txt"
stderr_file="${TMP_DIR}/stderr.txt"
PATH="${TMP_DIR}/bin:${PATH}" bash -c "
    source '${REPO_DIR}/init.sh'
    LAZY_COLOR=never
    sai vim htop
    saui htop
    gco -b 'feat/hello world'
" >"$stdout_file" 2>"$stderr_file"

assert_eq $'MOCK_SUDO_OUT:apt install -y vim htop\nMOCK_SUDO_OUT:apt remove -y htop\nMOCK_GIT_OUT:checkout -b feat/hello world' "$(cat "$stdout_file")" "sai, saui, and gco stdout clean"
assert_eq $'sudo apt install -y vim htop\nsudo apt remove -y htop\ngit checkout -b feat/hello\\ world' "$(cat "$stderr_file")" "sai, saui, and gco stderr trace"
assert_eq $'sudo apt install -y vim htop\nsudo apt remove -y htop\ngit checkout -b feat/hello world' "$(cat "$MOCK_LOG")" "mocks invoked in live mode"

# 4. Test ANSI blue color output & NO_COLOR behavior
color_err="${TMP_DIR}/color_err.txt"
PATH="${TMP_DIR}/bin:${PATH}" bash -c "
    source '${REPO_DIR}/init.sh'
    LAZY_COLOR=always
    dr sai vim
" >/dev/null 2>"$color_err"
assert_eq $'\033[1;34msudo apt install -y vim\033[0m' "$(cat "$color_err")" "blue ANSI escape emitted when LAZY_COLOR=always"

no_color_err="${TMP_DIR}/no_color_err.txt"
PATH="${TMP_DIR}/bin:${PATH}" bash -c "
    source '${REPO_DIR}/init.sh'
    LAZY_COLOR=always
    NO_COLOR=1
    dr sai vim
" >/dev/null 2>"$no_color_err"
assert_eq "sudo apt install -y vim" "$(cat "$no_color_err")" "NO_COLOR suppresses ANSI escapes"

# 5. Test dr (dry-run) does NOT execute mocks or raw commands and does not leak state
: > "$MOCK_LOG"
dr_out="${TMP_DIR}/dr_out.txt"
dr_err="${TMP_DIR}/dr_err.txt"
PATH="${TMP_DIR}/bin:${PATH}" bash -c "
    source '${REPO_DIR}/init.sh'
    LAZY_COLOR=never
    dr sai curl
    dr saui curl
    dr gco main
    dr echo should-not-print
    echo \"DRY_STATE=\${LAZY_DRY_RUN}\"
" >"$dr_out" 2>"$dr_err"

assert_eq "DRY_STATE=0" "$(cat "$dr_out")" "dr produces no command stdout and restores LAZY_DRY_RUN"
assert_eq $'sudo apt install -y curl\nsudo apt remove -y curl\ngit checkout main\necho should-not-print' "$(cat "$dr_err")" "dr prints traced commands to stderr"
assert_eq "" "$(cat "$MOCK_LOG")" "dr does not execute underlying commands"

# 6. Test composite functions (cd-work -> cb) and alias-on-alias (gcob -> gco) with indentation & cd in current shell
: > "$MOCK_LOG"
comp_out="${TMP_DIR}/comp_out.txt"
comp_err="${TMP_DIR}/comp_err.txt"
PATH="${TMP_DIR}/bin:${PATH}" bash -c "
    source '${REPO_DIR}/init.sh'
    LAZY_COLOR=never
    LAZY_WORK_DIR='${TMP_DIR}/work'
    mkdir -p '${TMP_DIR}/work/lazy-bashrc'

    cd-work() {
        lazy_run cd \"\${LAZY_WORK_DIR}/\${1:-}\"
    }
    lazy_register cd-work

    cb() {
        lazy_run cd-work lazy-bashrc
    }
    lazy_register cb

    lazy_alias gcob_alias gco -b

    cd '${TMP_DIR}'
    dr cb
    echo \"PWD_AFTER_DR=\${PWD}\"
    cb
    echo \"PWD_AFTER_CB=\${PWD}\"
    dr gcob_alias topic-1
" >"$comp_out" 2>"$comp_err"

assert_eq "PWD_AFTER_DR=${TMP_DIR}"$'\n'"PWD_AFTER_CB=${TMP_DIR}/work/lazy-bashrc" "$(cat "$comp_out")" "dr cb preserves PWD while live cb changes PWD"
expected_comp_err=$'cd-work lazy-bashrc\n  cd '"${TMP_DIR}"$'/work/lazy-bashrc\ncd-work lazy-bashrc\n  cd '"${TMP_DIR}"$'/work/lazy-bashrc\ngco -b topic-1\n  git checkout -b topic-1'
assert_eq "$expected_comp_err" "$(cat "$comp_err")" "nested indentation trace for composite functions and aliases"
assert_eq "" "$(cat "$MOCK_LOG")" "dr gcob_alias does not execute git"

# 7. Test install.sh and --uninstall in an isolated copy
inst_repo="${TMP_DIR}/repo"
mkdir -p "$inst_repo"
cp "${REPO_DIR}/install.sh" "${REPO_DIR}/init.sh" "${REPO_DIR}/config.env.example" "$inst_repo/"
cp -r "${REPO_DIR}/lib" "${REPO_DIR}/aliases" "$inst_repo/"
chmod +x "${inst_repo}/install.sh"

user_rc="${TMP_DIR}/home/.bashrc"
root_rc="${TMP_DIR}/root/.bashrc"
mkdir -p "$(dirname "$user_rc")" "$(dirname "$root_rc")"
printf '# existing user line\n' > "$user_rc"
printf '# existing root line\n' > "$root_rc"

mkdir -p "${TMP_DIR}/fzf_bin"
printf '#!/usr/bin/env bash\nexit 0\n' > "${TMP_DIR}/fzf_bin/fzf"
chmod +x "${TMP_DIR}/fzf_bin/fzf"

PATH="${TMP_DIR}/fzf_bin:${PATH}" "${inst_repo}/install.sh" --user-bashrc "$user_rc" --root-bashrc "$root_rc" >/dev/null
# Run a second time to verify idempotency
PATH="${TMP_DIR}/fzf_bin:${PATH}" "${inst_repo}/install.sh" --user-bashrc "$user_rc" --root-bashrc "$root_rc" >/dev/null

assert_eq "1" "$(grep -cF '# >>> lazy-bashrc >>>' "$user_rc")" "install adds single block to user bashrc"
assert_eq "1" "$(grep -cF '# >>> lazy-bashrc >>>' "$root_rc")" "install adds single block to root bashrc"
assert_contains "$(cat "$user_rc")" "# existing user line" "install preserves existing user bashrc content"
assert_contains "$(cat "$root_rc")" "# existing root line" "install preserves existing root bashrc content"
assert_eq "yes" "$([[ -f "${inst_repo}/config.env" ]] && echo yes || echo no)" "install creates config.env"

"${inst_repo}/install.sh" --uninstall --user-bashrc "$user_rc" --root-bashrc "$root_rc" >/dev/null
assert_not_contains "$(cat "$user_rc")" "lazy-bashrc" "uninstall removes block from user bashrc"
assert_not_contains "$(cat "$root_rc")" "lazy-bashrc" "uninstall removes block from root bashrc"
assert_contains "$(cat "$user_rc")" "# existing user line" "uninstall preserves existing user bashrc content"
assert_contains "$(cat "$root_rc")" "# existing root line" "uninstall preserves existing root bashrc content"

# 7b. Test sourcing install.sh in an interactive shell auto-sources user bashrc without leaking set -e
sourced_out="$(
    PATH="${TMP_DIR}/fzf_bin:${PATH}" bash --norc -i -c "
        source '${inst_repo}/install.sh' --user-bashrc '${user_rc}' --root-bashrc '${root_rc}' >/dev/null
        [[ \$- == *e* ]] && echo 'SETE_LEAK' || echo 'SETE_OK'
        declare -F sai >/dev/null && echo 'SOURCED_SAI_OK'
    " 2>/dev/null
)"
assert_contains "$sourced_out" "SETE_OK" "sourcing install.sh does not leak set -e"
assert_contains "$sourced_out" "SOURCED_SAI_OK" "sourcing install.sh auto-sources user bashrc into current shell"

# 7c. Test install.sh installs fzf via apt-get when fzf is missing
mkdir -p "${TMP_DIR}/no_fzf_bin" "${TMP_DIR}/apt_bin"
for tool in bash dirname readlink cat awk grep cp chmod mkdir rm mktemp test printf git sed tr cut; do
    tool_path="$(command -v "$tool" || true)"
    [[ -n "$tool_path" ]] && ln -sf "$tool_path" "${TMP_DIR}/no_fzf_bin/$tool"
done
apt_log="${TMP_DIR}/apt_install.log"
: > "$apt_log"
cat > "${TMP_DIR}/apt_bin/sudo" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "${apt_log}"
EOF
printf '#!/usr/bin/env bash\nexit 0\n' > "${TMP_DIR}/apt_bin/apt-get"
chmod +x "${TMP_DIR}/apt_bin/sudo" "${TMP_DIR}/apt_bin/apt-get"
PATH="${TMP_DIR}/apt_bin:${TMP_DIR}/no_fzf_bin" "${inst_repo}/install.sh" --user-bashrc "$user_rc" --root-bashrc "$root_rc" >/dev/null
assert_eq $'apt-get update\napt-get install -y fzf' "$(cat "$apt_log")" "install.sh installs fzf when missing"

# 7d. Test all tracked .sh files are executable and install.sh restores +x on stripped files
non_exec_repo_sh="$(git -C "${REPO_DIR}" ls-files -s -- '*.sh' | awk '$1 != "100755" { print $4 }')"
assert_eq "" "$non_exec_repo_sh" "all tracked .sh files in repo have git mode 100755"

chmod -x "${inst_repo}/install.sh" "${inst_repo}/init.sh" "${inst_repo}/lib/core.sh" "${inst_repo}/aliases/git.sh"
perm_out="$(
    PATH="${TMP_DIR}/fzf_bin:${PATH}" bash -c "
        shopt -u nullglob
        source '${inst_repo}/install.sh' --user-bashrc '${user_rc}' --root-bashrc '${root_rc}' >/dev/null
        shopt -q nullglob && echo 'PERM_NULLGLOB_LEAK' || echo 'PERM_NULLGLOB_OK'
    "
)"
assert_contains "$perm_out" "PERM_NULLGLOB_OK" "install.sh permission fix restores nullglob"
assert_eq "yes" "$([[ -x "${inst_repo}/install.sh" && -x "${inst_repo}/init.sh" && -x "${inst_repo}/lib/core.sh" && -x "${inst_repo}/aliases/git.sh" ]] && echo yes || echo no)" "install.sh ensures +x on repo .sh files"

chmod -x "${inst_repo}/aliases/git.sh"
mkdir -p "${TMP_DIR}/perm_mock_bin"
perm_sudo_log="${TMP_DIR}/perm_sudo.log"
: > "$perm_sudo_log"
cat > "${TMP_DIR}/perm_mock_bin/chmod" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
cat > "${TMP_DIR}/perm_mock_bin/sudo" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "${perm_sudo_log}"
EOF
chmod +x "${TMP_DIR}/perm_mock_bin/chmod" "${TMP_DIR}/perm_mock_bin/sudo"
perm_keep_out="$(
    PATH="${TMP_DIR}/perm_mock_bin:${TMP_DIR}/fzf_bin:${PATH}" bash -c "
        shopt -s nullglob
        source '${inst_repo}/install.sh' --user-bashrc '${user_rc}' --root-bashrc '${root_rc}' >/dev/null
        shopt -q nullglob && echo 'PERM_NULLGLOB_KEPT' || echo 'PERM_NULLGLOB_LOST'
    "
)"
assert_contains "$perm_keep_out" "PERM_NULLGLOB_KEPT" "install.sh permission fix preserves pre-enabled nullglob"
assert_contains "$(cat "$perm_sudo_log")" "chmod +x ${inst_repo}/aliases/git.sh" "install.sh falls back to sudo chmod +x when direct chmod fails"
chmod +x "${inst_repo}/aliases/git.sh"

# 8. Test external symlinked project bashrc loading (e.g. snake.bashrc) + broken symlink handling
proj_ext="${TMP_DIR}/external_snake"
proj_links="${TMP_DIR}/proj_links"
mkdir -p "$proj_ext" "$proj_links"
cat > "${proj_ext}/snake.bashrc" <<'EOF'
lazy_alias ms make snake-game

snake_ship() {
    lazy_run gco main
    lazy_run ms
}
lazy_register snake_ship
EOF

ln -s "${proj_ext}/snake.bashrc" "${proj_links}/snake.bashrc"
ln -s "${TMP_DIR}/does_not_exist.bashrc" "${proj_links}/broken.bashrc"

cat > "${TMP_DIR}/bin/make" <<EOF
#!/usr/bin/env bash
printf 'make %s\n' "\$*" >> "${MOCK_LOG}"
EOF
chmod +x "${TMP_DIR}/bin/make"

: > "$MOCK_LOG"
proj_err="${TMP_DIR}/proj_err.txt"
PATH="${TMP_DIR}/bin:${PATH}" bash -c "
    LAZY_PROJECTS_DIR='${proj_links}'
    # Simulate config.env override via XDG_CONFIG_HOME so init.sh uses proj_links
    xdg_dir='${TMP_DIR}/xdg/lazy-bashrc'
    mkdir -p \"\$xdg_dir\"
    printf 'LAZY_PROJECTS_DIR=%q\nLAZY_COLOR=never\n' '${proj_links}' > \"\${xdg_dir}/config.env\"
    XDG_CONFIG_HOME='${TMP_DIR}/xdg' source '${REPO_DIR}/init.sh'
    dr snake_ship
    ms --dry
" >/dev/null 2>"$proj_err"

proj_err_content="$(cat "$proj_err")"
assert_contains "$proj_err_content" "skipping broken or unreadable link" "broken project symlink warns cleanly without failing"
assert_contains "$proj_err_content" $'gco main\n  git checkout main\nms\n  make snake-game' "project function composes on top of lazy-bashrc aliases under dr"
assert_contains "$proj_err_content" "make snake-game --dry" "project alias ms forwards args"
assert_eq "make snake-game --dry" "$(cat "$MOCK_LOG")" "only live ms executes make while dr snake_ship skips git and make"

# 9. Test git aliases & workflow functions against a real temp git repo + bare remote
git_bare="${TMP_DIR}/remote.git"
git_work="${TMP_DIR}/work_repo"
git init --bare -b main "$git_bare" >/dev/null 2>&1
git clone "$git_bare" "$git_work" >/dev/null 2>&1
git -C "$git_work" config user.name "Test User"
git -C "$git_work" config user.email "test@example.com"
printf 'v1\n' > "${git_work}/tracked.txt"
printf 'other\n' > "${git_work}/other.txt"
git -C "$git_work" add tracked.txt other.txt
git -C "$git_work" commit -m "initial" >/dev/null 2>&1
git -C "$git_work" push -u origin main >/dev/null 2>&1
git -C "$git_work" checkout -b develop >/dev/null 2>&1
git -C "$git_work" checkout -b feature/alpha >/dev/null 2>&1
git -C "$git_work" checkout main >/dev/null 2>&1

# 9a. Test dr traces for gs, gb, g, gcom, gcod, gd, gds, gl, gcm, gcmm, gcp, grbs, grbsm, grbsd, gh, ghp, gth, gps, gpsf, gpsfff, gcob (arg & prompt)
git_dr_err="${TMP_DIR}/git_dr_err.txt"
bash -c "
    cd '${git_work}'
    source '${REPO_DIR}/init.sh'
    LAZY_COLOR=never
    dr gs
    dr gb
    dr g
    dr gcom
    dr gcod
    dr gd
    dr gds
    dr gl -n 5
    dr gcmm --no-edit
    dr gcm arg commit message
    dr gcm <<< '  prompted commit message  '
    dr gcp abc123
    dr grbs topic
    dr grbsm
    dr grbsd
    dr gh
    dr ghp
    dr gth pr list
    dr gps
    dr gpsf
    dr gpsfff
    dr gcob feat/arg-branch
    dr gcob <<< '  feat/from-prompt  '
" >/dev/null 2>"$git_dr_err"

git_dr_content="$(cat "$git_dr_err")"
assert_contains "$git_dr_content" "git status" "dr gs trace"
assert_contains "$git_dr_content" "git branch --show-current" "dr gb trace"
assert_contains "$git_dr_content" $'gb\n  git branch --show-current' "dr g nested trace"
assert_contains "$git_dr_content" $'gco main\n  git checkout main' "dr gcom nested trace"
assert_contains "$git_dr_content" $'gco develop\n  git checkout develop' "dr gcod nested trace"
assert_contains "$git_dr_content" "git diff" "dr gd trace"
assert_contains "$git_dr_content" $'gd --staged\n  git diff --staged' "dr gds nested trace"
assert_contains "$git_dr_content" "git log --oneline --graph --decorate -n 5" "dr gl trace"
assert_contains "$git_dr_content" "git commit --amend --no-edit" "dr gcmm trace"
assert_contains "$git_dr_content" "git commit -m arg\\ commit\\ message" "dr gcm with arg"
assert_contains "$git_dr_content" "git commit -m prompted\\ commit\\ message" "dr gcm prompts and trims message"
assert_contains "$git_dr_content" "git cherry-pick abc123" "dr gcp trace"
assert_contains "$git_dr_content" "git rebase -i topic" "dr grbs trace"
assert_contains "$git_dr_content" $'grbs main\n  git rebase -i main' "dr grbsm nested trace"
assert_contains "$git_dr_content" $'grbs develop\n  git rebase -i develop' "dr grbsd nested trace"
assert_contains "$git_dr_content" "git stash" "dr gh trace"
assert_contains "$git_dr_content" $'gh pop\n  git stash pop' "dr ghp nested trace"
assert_contains "$git_dr_content" "command gh pr list" "dr gth trace"
assert_contains "$git_dr_content" "git push origin main" "dr gps trace"
assert_contains "$git_dr_content" "git push --force-with-lease origin main" "dr gpsf trace"
assert_contains "$git_dr_content" "git push --force origin main" "dr gpsfff trace"
assert_contains "$git_dr_content" $'gco -b feat/arg-branch\n  git checkout -b feat/arg-branch' "dr gcob with arg"
assert_contains "$git_dr_content" $'gco -b feat/from-prompt\n  git checkout -b feat/from-prompt' "dr gcob prompts and trims branch name"

# 9b. Test live gcod, gcom, gcob (prompted), fgco (fzf + missing fzf check), gl, gcp
mkdir -p "${TMP_DIR}/fzf_bin"
cat > "${TMP_DIR}/fzf_bin/fzf" <<'EOF'
#!/usr/bin/env bash
query=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --query) query="${2:-}"; shift 2 ;;
        *) shift ;;
    esac
done
if [[ -n "$query" ]]; then
    grep -m1 "$query"
else
    grep -m1 '^develop$'
fi
EOF
chmod +x "${TMP_DIR}/fzf_bin/fzf"

live_git_out="${TMP_DIR}/live_git_out.txt"
PATH="${TMP_DIR}/fzf_bin:${PATH}" bash -c "
    cd '${git_work}'
    source '${REPO_DIR}/init.sh'
    LAZY_COLOR=never
    gcod
    echo \"AFTER_GCOD=\$(git branch --show-current)\"
    gcom
    echo \"AFTER_GCOM=\$(git branch --show-current)\"
    gcob <<< 'feat/live-prompt'
    echo \"AFTER_GCOB=\$(git branch --show-current)\"
    printf 'cherry\n' > '${git_work}/cherry.txt'
    git add cherry.txt && git commit -m 'cherry commit' >/dev/null
    cherry_sha=\$(git rev-parse HEAD)
    fgco alpha
    echo \"AFTER_FGCO_QUERY=\$(git branch --show-current)\"
    gcp \"\$cherry_sha\" >/dev/null
    gl -n 2
    fgco
    echo \"AFTER_FGCO_PICK=\$(git branch --show-current)\"
" >"$live_git_out" 2>/dev/null

live_git_content="$(cat "$live_git_out")"
assert_contains "$live_git_content" "AFTER_GCOD=develop" "gcod checks out develop"
assert_contains "$live_git_content" "AFTER_GCOM=main" "gcom checks out main"
assert_contains "$live_git_content" "AFTER_GCOB=feat/live-prompt" "gcob creates and checks out prompted branch"
assert_contains "$live_git_content" "AFTER_FGCO_QUERY=feature/alpha" "fgco passes query to fzf and checks out feature/alpha"
assert_contains "$live_git_content" "AFTER_FGCO_PICK=develop" "fgco uses fzf interactively without query"
assert_contains "$live_git_content" "cherry commit" "gcp cherry-picks commit and gl prints oneline log"
assert_contains "$live_git_content" "* " "gl renders commit graph"
assert_contains "$live_git_content" "HEAD -> feature/alpha" "gl renders branch decoration"

missing_fzf_err="$(
    PATH="${TMP_DIR}/no_fzf_bin" bash -c "
        cd '${git_work}'
        source '${REPO_DIR}/init.sh'
        fgco
    " 2>&1 || true
)"
assert_contains "$missing_fzf_err" "fgco: fzf is required" "fgco reports missing fzf clearly"

# 9c. Test gam (only unstaged modified files, not untracked or already staged) + gacmmnp (dr & live)
bash -c "
    cd '${git_work}'
    source '${REPO_DIR}/init.sh'
    LAZY_COLOR=never
    gcob feat/amend-push >/dev/null 2>&1
    printf 'base\n' > '${git_work}/tracked.txt'
    git add tracked.txt && git commit -m 'base feature' >/dev/null
    gps >/dev/null 2>&1
"
printf 'modified\n' > "${git_work}/tracked.txt"
printf 'untracked\n' > "${git_work}/untracked.txt"
printf 'pre-staged\n' > "${git_work}/prestaged.txt"
git -C "$git_work" add prestaged.txt

gacmmnp_dr_err="${TMP_DIR}/gacmmnp_dr_err.txt"
bash -c "
    cd '${git_work}'
    source '${REPO_DIR}/init.sh'
    LAZY_COLOR=never
    dr gacmmnp --no-edit
" >/dev/null 2>"$gacmmnp_dr_err"

gacmmnp_dr_content="$(cat "$gacmmnp_dr_err")"
assert_contains "$gacmmnp_dr_content" $'gam\n  gs\n    git status\n  git add -- tracked.txt' "dr gacmmnp traces gam -> gs and adds only unstaged modified file"
assert_contains "$gacmmnp_dr_content" $'gcmm --no-edit\n  git commit --amend --no-edit' "dr gacmmnp traces gcmm"
assert_contains "$gacmmnp_dr_content" $'gpsf\n  git push --force-with-lease origin feat/amend-push' "dr gacmmnp traces gpsf"
assert_eq " M tracked.txt" "$(git -C "$git_work" status --porcelain | grep ' tracked\.txt$')" "dr gacmmnp leaves tracked.txt unstaged"

# Now run live gacmmnp --no-edit and verify untracked.txt stays untracked, tracked.txt is amended & pushed
bash -c "
    cd '${git_work}'
    source '${REPO_DIR}/init.sh'
    LAZY_COLOR=never
    gacmmnp --no-edit
" >/dev/null 2>&1

assert_eq "?? untracked.txt" "$(git -C "$git_work" status --porcelain)" "live gacmmnp commits tracked & prestaged files while leaving untracked.txt untracked"
assert_eq "$(git -C "$git_work" rev-parse HEAD)" "$(git -C "$git_bare" rev-parse refs/heads/feat/amend-push)" "live gacmmnp force-pushes amended commit to origin"

# 9d. Test live grbs, grbsm, and grbsd in an isolated repo
rebase_repo="${TMP_DIR}/rebase_repo"
git init -b main "$rebase_repo" >/dev/null 2>&1
git -C "$rebase_repo" config user.name "Test User"
git -C "$rebase_repo" config user.email "test@example.com"
printf 'base\n' > "${rebase_repo}/app.txt"
git -C "$rebase_repo" add app.txt
git -C "$rebase_repo" commit -m "base" >/dev/null 2>&1
base_sha="$(git -C "$rebase_repo" rev-parse HEAD)"

git -C "$rebase_repo" checkout -b develop >/dev/null 2>&1
printf 'dev1\n' > "${rebase_repo}/dev.txt"
git -C "$rebase_repo" add dev.txt
git -C "$rebase_repo" commit -m "develop commit" >/dev/null 2>&1

git -C "$rebase_repo" checkout main >/dev/null 2>&1
printf 'main1\n' > "${rebase_repo}/main.txt"
git -C "$rebase_repo" add main.txt
git -C "$rebase_repo" commit -m "main commit" >/dev/null 2>&1

git -C "$rebase_repo" checkout -b topic "$base_sha" >/dev/null 2>&1
printf 'topic1\n' > "${rebase_repo}/topic.txt"
git -C "$rebase_repo" add topic.txt
git -C "$rebase_repo" commit -m "topic commit" >/dev/null 2>&1

git -C "$rebase_repo" checkout -b feat/rebase-test "$base_sha" >/dev/null 2>&1
printf 'feat1\n' > "${rebase_repo}/feat.txt"
git -C "$rebase_repo" add feat.txt
git -C "$rebase_repo" commit -m "feature commit" >/dev/null 2>&1

seq_log="${TMP_DIR}/seq_editor.log"
: > "$seq_log"
cat > "${TMP_DIR}/seq_editor.sh" <<EOF
#!/usr/bin/env bash
printf 'seq_editor:%s\n' "\$1" >> "${seq_log}"
EOF
chmod +x "${TMP_DIR}/seq_editor.sh"

live_rebase_out="$(
    GIT_SEQUENCE_EDITOR="${TMP_DIR}/seq_editor.sh" bash -c "
        cd '${rebase_repo}'
        source '${REPO_DIR}/init.sh'
        LAZY_COLOR=never
        grbsd >/dev/null 2>&1
        git merge-base --is-ancestor develop HEAD && echo 'REBASED_DEVELOP=yes'
        grbsm >/dev/null 2>&1
        git merge-base --is-ancestor main HEAD && echo 'REBASED_MAIN=yes'
        grbs topic >/dev/null 2>&1
        git merge-base --is-ancestor topic HEAD && echo 'REBASED_TOPIC=yes'
    " 2>/dev/null
)"

assert_contains "$live_rebase_out" "REBASED_DEVELOP=yes" "grbsd rebases current branch onto develop"
assert_contains "$live_rebase_out" "REBASED_MAIN=yes" "grbsm rebases current branch onto main"
assert_contains "$live_rebase_out" "REBASED_TOPIC=yes" "grbs <branch> rebases current branch onto target branch"
assert_eq "3" "$(wc -l < "$seq_log" | tr -d ' ')" "grbsd, grbsm, and grbs invoke interactive rebase sequence editor"

# 9e. Test live gd and gds in an isolated repo
diff_repo="${TMP_DIR}/diff_repo"
git init -b main "$diff_repo" >/dev/null 2>&1
git -C "$diff_repo" config user.name "Test User"
git -C "$diff_repo" config user.email "test@example.com"
printf 'base\n' > "${diff_repo}/app.txt"
printf 'staged_base\n' > "${diff_repo}/staged.txt"
git -C "$diff_repo" add app.txt staged.txt
git -C "$diff_repo" commit -m "base" >/dev/null 2>&1

printf 'unstaged_change\n' >> "${diff_repo}/app.txt"
printf 'staged_change\n' >> "${diff_repo}/staged.txt"
git -C "$diff_repo" add staged.txt

live_diff_out="$(
    bash -c "
        cd '${diff_repo}'
        source '${REPO_DIR}/init.sh'
        LAZY_COLOR=never
        echo '===GD==='
        gd
        echo '===GDS==='
        gds
    " 2>/dev/null
)"

gd_part="${live_diff_out#*===GD===}"
gd_part="${gd_part%%===GDS===*}"
gds_part="${live_diff_out#*===GDS===}"

assert_contains "$gd_part" "+unstaged_change" "gd shows unstaged diff"
assert_not_contains "$gd_part" "+staged_change" "gd excludes staged-only diff"
assert_contains "$gds_part" "+staged_change" "gds shows staged diff"
assert_not_contains "$gds_part" "+unstaged_change" "gds excludes unstaged diff"

# 9f. Test live gh (git stash), ghp (git stash pop), and gth (command gh)
mkdir -p "${TMP_DIR}/gh_bin"
cat > "${TMP_DIR}/gh_bin/gh" <<EOF
#!/usr/bin/env bash
printf 'gh %s\n' "\$*" >> "${MOCK_LOG}"
printf 'MOCK_GH_OUT:%s\n' "\$*"
EOF
chmod +x "${TMP_DIR}/gh_bin/gh"
: > "$MOCK_LOG"

live_stash_gth_out="$(
    PATH="${TMP_DIR}/gh_bin:${PATH}" bash -c "
        cd '${diff_repo}'
        source '${REPO_DIR}/init.sh'
        LAZY_COLOR=never
        gh >/dev/null
        echo \"STATUS_AFTER_GH=\$(git status --porcelain)\"
        ghp >/dev/null
        echo \"STATUS_AFTER_GHP=\$(git status --porcelain | tr '\n' ',')\"
        gth pr list --state open
    " 2>/dev/null
)"

assert_eq "" "$(printf '%s\n' "$live_stash_gth_out" | sed -n 's/^STATUS_AFTER_GH=//p')" "gh stashes staged and unstaged changes"
assert_contains "$live_stash_gth_out" "STATUS_AFTER_GHP= M app.txt," "ghp pops stashed changes back into working tree"
assert_contains "$live_stash_gth_out" "MOCK_GH_OUT:pr list --state open" "gth runs external gh CLI bypassing gh stash function"
assert_eq "gh pr list --state open" "$(cat "$MOCK_LOG")" "only gth invokes external gh binary"

# 9g. Test LAZY_MAIN_BRANCH configuration (e.g. master) via config.env for gcom and grbsm
master_repo="${TMP_DIR}/master_repo"
master_xdg="${TMP_DIR}/master_xdg/lazy-bashrc"
mkdir -p "$master_xdg"
printf 'LAZY_MAIN_BRANCH="master"\nLAZY_COLOR=never\n' > "${master_xdg}/config.env"

git init -b master "$master_repo" >/dev/null 2>&1
git -C "$master_repo" config user.name "Test User"
git -C "$master_repo" config user.email "test@example.com"
printf 'base\n' > "${master_repo}/base.txt"
git -C "$master_repo" add base.txt
git -C "$master_repo" commit -m "base" >/dev/null 2>&1
master_base_sha="$(git -C "$master_repo" rev-parse HEAD)"

printf 'master1\n' > "${master_repo}/master.txt"
git -C "$master_repo" add master.txt
git -C "$master_repo" commit -m "master commit" >/dev/null 2>&1

git -C "$master_repo" checkout -b feat/master-test "$master_base_sha" >/dev/null 2>&1
printf 'feat1\n' > "${master_repo}/feat.txt"
git -C "$master_repo" add feat.txt
git -C "$master_repo" commit -m "feature commit" >/dev/null 2>&1

master_dr_err="${TMP_DIR}/master_dr_err.txt"
master_out="$(
    GIT_SEQUENCE_EDITOR="${TMP_DIR}/seq_editor.sh" bash -c "
        cd '${master_repo}'
        XDG_CONFIG_HOME='${TMP_DIR}/master_xdg' source '${REPO_DIR}/init.sh'
        bash -c 'echo \"SUBSHELL_MAIN=\${LAZY_MAIN_BRANCH}\"'
        dr gcom
        dr grbsm
        grbsm >/dev/null 2>&1
        git merge-base --is-ancestor master HEAD && echo 'REBASED_MASTER=yes'
        gcom >/dev/null 2>&1
        echo \"AFTER_GCOM_MASTER=\$(git branch --show-current)\"
        echo \"LIVE_GB=\$(gb)\"
        echo \"LIVE_G=\$(g)\"
    " 2>"$master_dr_err"
)"
master_dr_content="$(cat "$master_dr_err")"
assert_contains "$master_out" "SUBSHELL_MAIN=master" "configured LAZY_MAIN_BRANCH=master is exported to subshells"
assert_contains "$master_dr_content" $'gco master\n  git checkout master' "dr gcom uses configured LAZY_MAIN_BRANCH=master"
assert_contains "$master_dr_content" $'grbs master\n  git rebase -i master' "dr grbsm uses configured LAZY_MAIN_BRANCH=master"
assert_contains "$master_out" "REBASED_MASTER=yes" "grbsm rebases onto configured master branch"
assert_contains "$master_out" "AFTER_GCOM_MASTER=master" "gcom checks out configured master branch"
assert_contains "$master_out" "LIVE_GB=master" "gb prints current git branch"
assert_contains "$master_out" "LIVE_G=master" "g prints current git branch"

# 9h. Test live gcm (arg message, prompted message, and empty message rejection)
live_gcm_out="$(
    bash -c "
        cd '${diff_repo}'
        source '${REPO_DIR}/init.sh'
        LAZY_COLOR=never
        git add app.txt
        gcm feat: commit via args >/dev/null
        echo \"GCM_ARG_MSG=\$(git log -1 --format=%s)\"
        printf 'prompt_line\n' >> app.txt
        git add app.txt
        gcm <<< '  feat: commit via prompt  ' >/dev/null
        echo \"GCM_PROMPT_MSG=\$(git log -1 --format=%s)\"
        printf 'empty_line\n' >> app.txt
        git add app.txt
        gcm <<< '   ' >/dev/null 2>&1 && echo 'EMPTY_GCM=accepted' || echo 'EMPTY_GCM=rejected'
        echo \"GCM_AFTER_EMPTY=\$(git log -1 --format=%s)\"
    " 2>/dev/null
)"
assert_contains "$live_gcm_out" "GCM_ARG_MSG=feat: commit via args" "gcm commits with inline message arguments"
assert_contains "$live_gcm_out" "GCM_PROMPT_MSG=feat: commit via prompt" "gcm prompts and commits with trimmed message"
assert_contains "$live_gcm_out" "EMPTY_GCM=rejected" "gcm rejects blank prompted message"
assert_contains "$live_gcm_out" "GCM_AFTER_EMPTY=feat: commit via prompt" "gcm does not commit when blank message is entered"

# 9i. Test gsmur (git submodule update --recursive): dr traces, live nested submodule update & --init forwarding, and lazy-help
gsmur_inner_origin="${TMP_DIR}/gsmur_inner_origin"
gsmur_outer_origin="${TMP_DIR}/gsmur_outer_origin"
gsmur_super_origin="${TMP_DIR}/gsmur_super_origin"
gsmur_super_clone="${TMP_DIR}/gsmur_super_clone"

git init -b main "$gsmur_inner_origin" >/dev/null 2>&1
git -C "$gsmur_inner_origin" config user.name "Test User"
git -C "$gsmur_inner_origin" config user.email "test@example.com"
printf 'inner_v1\n' > "${gsmur_inner_origin}/inner.txt"
git -C "$gsmur_inner_origin" add inner.txt
git -C "$gsmur_inner_origin" commit -m "inner v1" >/dev/null 2>&1

git init -b main "$gsmur_outer_origin" >/dev/null 2>&1
git -C "$gsmur_outer_origin" config user.name "Test User"
git -C "$gsmur_outer_origin" config user.email "test@example.com"
printf 'outer_v1\n' > "${gsmur_outer_origin}/outer.txt"
git -C "$gsmur_outer_origin" add outer.txt
git -C "$gsmur_outer_origin" -c protocol.file.allow=always submodule add "$gsmur_inner_origin" inner >/dev/null 2>&1
git -C "$gsmur_outer_origin" commit -m "outer v1 with inner" >/dev/null 2>&1

git init -b main "$gsmur_super_origin" >/dev/null 2>&1
git -C "$gsmur_super_origin" config user.name "Test User"
git -C "$gsmur_super_origin" config user.email "test@example.com"
printf 'super_v1\n' > "${gsmur_super_origin}/super.txt"
git -C "$gsmur_super_origin" add super.txt
git -C "$gsmur_super_origin" -c protocol.file.allow=always submodule add "$gsmur_outer_origin" outer >/dev/null 2>&1
git -C "$gsmur_super_origin" commit -m "super v1 with outer" >/dev/null 2>&1

git clone "$gsmur_super_origin" "$gsmur_super_clone" >/dev/null 2>&1

gsmur_dr_out="${TMP_DIR}/gsmur_dr_out.txt"
gsmur_dr_err="${TMP_DIR}/gsmur_dr_err.txt"
GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=protocol.file.allow GIT_CONFIG_VALUE_0=always bash -c "
    cd '${gsmur_super_clone}'
    source '${REPO_DIR}/init.sh'
    LAZY_COLOR=never
    dr gsmur
    dr gsmur --init
" >"$gsmur_dr_out" 2>"$gsmur_dr_err"

assert_eq "" "$(cat "$gsmur_dr_out")" "dr gsmur produces no stdout"
assert_eq $'git submodule update --recursive\ngit submodule update --recursive --init' "$(cat "$gsmur_dr_err")" "dr gsmur and dr gsmur --init print expected traces"
assert_eq "no" "$([[ -f "${gsmur_super_clone}/outer/outer.txt" || -f "${gsmur_super_clone}/outer/inner/inner.txt" ]] && echo yes || echo no)" "dr gsmur --init does not initialize submodules"

# Live gsmur --init populates both outer and nested inner submodules
GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=protocol.file.allow GIT_CONFIG_VALUE_0=always bash -c "
    cd '${gsmur_super_clone}'
    source '${REPO_DIR}/init.sh'
    LAZY_COLOR=never
    gsmur --init
" >/dev/null 2>&1

assert_eq "outer_v1" "$(cat "${gsmur_super_clone}/outer/outer.txt")" "live gsmur --init populates outer submodule"
assert_eq "inner_v1" "$(cat "${gsmur_super_clone}/outer/inner/inner.txt")" "live gsmur --init populates nested inner submodule recursively"

# Advance inner -> outer -> super, pull super_clone, verify dr gsmur does not update, then live gsmur updates recursively
printf 'inner_v2\n' > "${gsmur_inner_origin}/inner.txt"
git -C "$gsmur_inner_origin" add inner.txt
git -C "$gsmur_inner_origin" commit -m "inner v2" >/dev/null 2>&1

git -C "${gsmur_outer_origin}/inner" -c protocol.file.allow=always pull origin main >/dev/null 2>&1
git -C "$gsmur_outer_origin" add inner
git -C "$gsmur_outer_origin" commit -m "outer bumps inner to v2" >/dev/null 2>&1

git -C "${gsmur_super_origin}/outer" -c protocol.file.allow=always pull origin main >/dev/null 2>&1
git -C "$gsmur_super_origin" add outer
git -C "$gsmur_super_origin" commit -m "super bumps outer" >/dev/null 2>&1

git -C "$gsmur_super_clone" pull origin main >/dev/null 2>&1

gsmur_dr2_out="${TMP_DIR}/gsmur_dr2_out.txt"
gsmur_dr2_err="${TMP_DIR}/gsmur_dr2_err.txt"
GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=protocol.file.allow GIT_CONFIG_VALUE_0=always bash -c "
    cd '${gsmur_super_clone}'
    source '${REPO_DIR}/init.sh'
    LAZY_COLOR=never
    dr gsmur
" >"$gsmur_dr2_out" 2>"$gsmur_dr2_err"

assert_eq "" "$(cat "$gsmur_dr2_out")" "dr gsmur after superproject pull produces no stdout"
assert_eq "git submodule update --recursive" "$(cat "$gsmur_dr2_err")" "dr gsmur after superproject pull traces expected command"
assert_eq "inner_v1" "$(cat "${gsmur_super_clone}/outer/inner/inner.txt")" "dr gsmur does not mutate nested submodule state"

GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=protocol.file.allow GIT_CONFIG_VALUE_0=always bash -c "
    cd '${gsmur_super_clone}'
    source '${REPO_DIR}/init.sh'
    LAZY_COLOR=never
    gsmur
" >/dev/null 2>&1

assert_eq "inner_v2" "$(cat "${gsmur_super_clone}/outer/inner/inner.txt")" "live gsmur recursively updates nested submodule to new recorded commit"

gsmur_help_out="$(
    bash -c "
        source '${REPO_DIR}/init.sh'
        LAZY_COLOR=never
        lazy-help gsmur
    "
)"
assert_contains "$gsmur_help_out" "╭─ gsmur  (git commands)" "lazy-help gsmur shows git commands category"
assert_contains "$gsmur_help_out" "Expands to: git submodule update --recursive" "lazy-help gsmur shows expansion"
assert_contains "$gsmur_help_out" "Recursively update git submodules to their recorded commits." "lazy-help gsmur shows documentation"

# 9j. Test gdd (dr nested trace, clean stdout, no execution, live diff vs develop + extra args, and lazy-help)
: > "$MOCK_LOG"
gdd_dr_out="${TMP_DIR}/gdd_dr_out.txt"
gdd_dr_err="${TMP_DIR}/gdd_dr_err.txt"
PATH="${TMP_DIR}/bin:${PATH}" bash -c "
    source '${REPO_DIR}/init.sh'
    LAZY_COLOR=never
    dr gdd
    dr gdd --stat
" >"$gdd_dr_out" 2>"$gdd_dr_err"

assert_eq "" "$(cat "$gdd_dr_out")" "dr gdd produces no stdout"
assert_eq "" "$(cat "$MOCK_LOG")" "dr gdd does not execute git"
assert_eq $'gd develop\n  git diff develop\ngd develop --stat\n  git diff develop --stat' "$(cat "$gdd_dr_err")" "dr gdd and dr gdd --stat print expected nested traces"

gdd_repo="${TMP_DIR}/gdd_repo"
git init -b develop "$gdd_repo" >/dev/null 2>&1
git -C "$gdd_repo" config user.name "Test User"
git -C "$gdd_repo" config user.email "test@example.com"
printf 'base_app\n' > "${gdd_repo}/app.txt"
printf 'base_other\n' > "${gdd_repo}/other.txt"
git -C "$gdd_repo" add app.txt other.txt
git -C "$gdd_repo" commit -m "develop base" >/dev/null 2>&1

gdd_clean_out="$(
    bash -c "
        cd '${gdd_repo}'
        source '${REPO_DIR}/init.sh'
        LAZY_COLOR=never
        gdd
    " 2>/dev/null
)"
assert_eq "" "$gdd_clean_out" "live gdd produces empty diff on clean develop branch"

git -C "$gdd_repo" checkout -b feat/gdd-test >/dev/null 2>&1
printf 'feature_commit_line\n' >> "${gdd_repo}/app.txt"
git -C "$gdd_repo" add app.txt
git -C "$gdd_repo" commit -m "feature commit" >/dev/null 2>&1
printf 'working_tree_line\n' >> "${gdd_repo}/other.txt"

gdd_live_out="${TMP_DIR}/gdd_live_out.txt"
gdd_live_err="${TMP_DIR}/gdd_live_err.txt"
bash -c "
    cd '${gdd_repo}'
    source '${REPO_DIR}/init.sh'
    LAZY_COLOR=never
    echo '===GDD_ALL==='
    gdd
    echo '===GDD_STAT==='
    gdd --stat
    echo '===GDD_PATH==='
    gdd -- app.txt
" >"$gdd_live_out" 2>"$gdd_live_err"

gdd_live_content="$(cat "$gdd_live_out")"
gdd_all_part="${gdd_live_content#*===GDD_ALL===}"
gdd_all_part="${gdd_all_part%%===GDD_STAT===*}"
gdd_stat_part="${gdd_live_content#*===GDD_STAT===}"
gdd_stat_part="${gdd_stat_part%%===GDD_PATH===*}"
gdd_path_part="${gdd_live_content#*===GDD_PATH===}"

assert_contains "$gdd_all_part" "+feature_commit_line" "live gdd shows committed feature diff against develop"
assert_contains "$gdd_all_part" "+working_tree_line" "live gdd includes working-tree changes against develop"
assert_contains "$gdd_stat_part" "app.txt" "live gdd --stat lists modified committed file"
assert_contains "$gdd_stat_part" "other.txt" "live gdd --stat lists modified working-tree file"
assert_contains "$gdd_stat_part" "2 files changed" "live gdd --stat shows diffstat summary"
assert_not_contains "$gdd_stat_part" "+feature_commit_line" "live gdd --stat suppresses patch hunk lines"
assert_contains "$gdd_path_part" "+feature_commit_line" "live gdd -- app.txt shows filtered file diff"
assert_not_contains "$gdd_path_part" "+working_tree_line" "live gdd -- app.txt excludes other files"
assert_eq $'gd develop\n  git diff develop\ngd develop --stat\n  git diff develop --stat\ngd develop -- app.txt\n  git diff develop -- app.txt' "$(cat "$gdd_live_err")" "live gdd traces nested gd develop commands on stderr"

gdd_help_out="$(
    bash -c "
        source '${REPO_DIR}/init.sh'
        LAZY_COLOR=never
        lazy-help gdd
    "
)"
assert_contains "$gdd_help_out" "╭─ gdd  (git commands)" "lazy-help gdd shows git commands category"
assert_contains "$gdd_help_out" "Expands to: gd develop" "lazy-help gdd shows gd develop expansion"
assert_contains "$gdd_help_out" "Show git diff against develop." "lazy-help gdd shows gdd documentation"

# 9k. Test gcl (git clone --recursive): dr trace, live recursive clone with submodule, and lazy-help
gcl_sub_bare="${TMP_DIR}/gcl_sub.git"
gcl_sub_init="${TMP_DIR}/gcl_sub_init"
gcl_parent_bare="${TMP_DIR}/gcl_parent.git"
gcl_parent_init="${TMP_DIR}/gcl_parent_init"
gcl_dr_target="${TMP_DIR}/gcl_dr_target"
gcl_live_target="${TMP_DIR}/gcl_live_target"

git init --bare -b main "$gcl_sub_bare" >/dev/null 2>&1
git clone "$gcl_sub_bare" "$gcl_sub_init" >/dev/null 2>&1
git -C "$gcl_sub_init" config user.name "Test User"
git -C "$gcl_sub_init" config user.email "test@example.com"
printf 'hello from submodule\n' > "${gcl_sub_init}/sub.txt"
git -C "$gcl_sub_init" add sub.txt
git -C "$gcl_sub_init" commit -m "initial submodule" >/dev/null 2>&1
git -C "$gcl_sub_init" push -u origin main >/dev/null 2>&1

git init --bare -b main "$gcl_parent_bare" >/dev/null 2>&1
git clone "$gcl_parent_bare" "$gcl_parent_init" >/dev/null 2>&1
git -C "$gcl_parent_init" config user.name "Test User"
git -C "$gcl_parent_init" config user.email "test@example.com"
printf 'hello from parent\n' > "${gcl_parent_init}/parent.txt"
git -C "$gcl_parent_init" add parent.txt
git -C "$gcl_parent_init" -c protocol.file.allow=always submodule add "$gcl_sub_bare" libs/sub >/dev/null 2>&1
git -C "$gcl_parent_init" commit -m "initial parent with submodule" >/dev/null 2>&1
git -C "$gcl_parent_init" push -u origin main >/dev/null 2>&1

gcl_dr_out="${TMP_DIR}/gcl_dr_out.txt"
gcl_dr_err="${TMP_DIR}/gcl_dr_err.txt"
bash -c "
    source '${REPO_DIR}/init.sh'
    LAZY_COLOR=never
    dr gcl --branch main '${gcl_parent_bare}' '${gcl_dr_target}'
" >"$gcl_dr_out" 2>"$gcl_dr_err"

assert_eq "" "$(cat "$gcl_dr_out")" "dr gcl produces no stdout"
assert_eq "git clone --recursive --branch main ${gcl_parent_bare} ${gcl_dr_target}" "$(cat "$gcl_dr_err")" "dr gcl traces git clone --recursive with forwarded args on stderr"
assert_eq "no" "$([[ -e "$gcl_dr_target" ]] && echo yes || echo no)" "dr gcl does not clone or create target directory"

gcl_live_err="${TMP_DIR}/gcl_live_err.txt"
GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=protocol.file.allow GIT_CONFIG_VALUE_0=always bash -c "
    source '${REPO_DIR}/init.sh'
    LAZY_COLOR=never
    gcl --branch main '${gcl_parent_bare}' '${gcl_live_target}'
" >/dev/null 2>"$gcl_live_err"

assert_contains "$(cat "$gcl_live_err")" "git clone --recursive --branch main ${gcl_parent_bare} ${gcl_live_target}" "live gcl traces git clone --recursive on stderr"
assert_eq "hello from parent" "$(cat "${gcl_live_target}/parent.txt")" "live gcl clones parent repository files"
assert_eq "hello from submodule" "$(cat "${gcl_live_target}/libs/sub/sub.txt")" "live gcl recursively clones and populates git submodules"
assert_eq "yes" "$([[ -e "${gcl_live_target}/libs/sub/.git" ]] && echo yes || echo no)" "live gcl initializes submodule git metadata"

gcl_help_out="$(
    bash -c "
        source '${REPO_DIR}/init.sh'
        LAZY_COLOR=never
        lazy-help gcl
    "
)"
assert_contains "$gcl_help_out" "╭─ gcl  (git commands)" "lazy-help gcl shows git commands category"
assert_contains "$gcl_help_out" "Expands to: git clone --recursive" "lazy-help gcl shows git clone --recursive expansion"
assert_contains "$gcl_help_out" "Clone a git repository recursively including submodules." "lazy-help gcl shows documentation"

# 9l. Test gdm (dr traces with default main, LAZY_MAIN_BRANCH=master & runtime overrides, live diff, arg forwarding, and lazy-help)
gdm_main_repo="${TMP_DIR}/gdm_main_repo"
git init -b main "$gdm_main_repo" >/dev/null 2>&1
git -C "$gdm_main_repo" config user.name "Test User"
git -C "$gdm_main_repo" config user.email "test@example.com"
printf 'base_line\n' > "${gdm_main_repo}/base.txt"
git -C "$gdm_main_repo" add base.txt
git -C "$gdm_main_repo" commit -m "base" >/dev/null 2>&1
git -C "$gdm_main_repo" checkout -b feat/gdm-test >/dev/null 2>&1
printf 'feat_line\n' >> "${gdm_main_repo}/base.txt"
printf 'extra_line\n' > "${gdm_main_repo}/extra.txt"
git -C "$gdm_main_repo" add base.txt extra.txt
git -C "$gdm_main_repo" commit -m "feature changes" >/dev/null 2>&1

gdm_alias_out="$(
    bash -c "
        shopt -s expand_aliases
        alias gdm='echo old_gdm'
        XDG_CONFIG_HOME='${TMP_DIR}/gdm_empty_xdg' source '${REPO_DIR}/init.sh'
        alias gdm >/dev/null 2>&1 && echo 'GDM_ALIAS_STILL_SET' || echo 'GDM_ALIAS_CLEARED'
        declare -F gdm >/dev/null && echo 'GDM_FN_OK'
    " 2>/dev/null
)"
assert_eq $'GDM_ALIAS_CLEARED\nGDM_FN_OK' "$gdm_alias_out" "init.sh clears pre-existing gdm alias with expand_aliases enabled and defines gdm function"

: > "$MOCK_LOG"
gdm_dr_out="${TMP_DIR}/gdm_dr_out.txt"
gdm_dr_err="${TMP_DIR}/gdm_dr_err.txt"
PATH="${TMP_DIR}/bin:${PATH}" bash -c "
    cd '${gdm_main_repo}'
    unset LAZY_MAIN_BRANCH
    XDG_CONFIG_HOME='${TMP_DIR}/gdm_empty_xdg' source '${REPO_DIR}/init.sh'
    LAZY_COLOR=never
    dr gdm
    dr gdm --stat
" >"$gdm_dr_out" 2>"$gdm_dr_err"
assert_eq "" "$(cat "$gdm_dr_out")" "dr gdm produces no stdout"
assert_eq "" "$(cat "$MOCK_LOG")" "dr gdm does not invoke git"
assert_eq $'gd main\n  git diff main\ngd main --stat\n  git diff main --stat' "$(cat "$gdm_dr_err")" "dr gdm prints nested gd -> git diff traces with default main and extra args"

: > "$MOCK_LOG"
gdm_dyn_out="${TMP_DIR}/gdm_dyn_out.txt"
gdm_dyn_err="${TMP_DIR}/gdm_dyn_err.txt"
PATH="${TMP_DIR}/bin:${PATH}" bash -c "
    cd '${gdm_main_repo}'
    unset LAZY_MAIN_BRANCH
    XDG_CONFIG_HOME='${TMP_DIR}/gdm_empty_xdg' source '${REPO_DIR}/init.sh'
    LAZY_COLOR=never
    LAZY_MAIN_BRANCH=develop dr gdm --name-only
    LAZY_MAIN_BRANCH='' dr gdm
" >"$gdm_dyn_out" 2>"$gdm_dyn_err"
assert_eq "" "$(cat "$gdm_dyn_out")" "dr gdm with runtime LAZY_MAIN_BRANCH overrides produces no stdout"
assert_eq "" "$(cat "$MOCK_LOG")" "dr gdm with runtime LAZY_MAIN_BRANCH overrides does not invoke git"
assert_eq $'gd develop --name-only\n  git diff develop --name-only\ngd main\n  git diff main' "$(cat "$gdm_dyn_err")" "gdm dynamically reads LAZY_MAIN_BRANCH at runtime and falls back to main when empty"

gdm_live_err="${TMP_DIR}/gdm_live_err.txt"
gdm_live_out="$(
    bash -c "
        cd '${gdm_main_repo}'
        unset LAZY_MAIN_BRANCH
        XDG_CONFIG_HOME='${TMP_DIR}/gdm_empty_xdg' source '${REPO_DIR}/init.sh'
        LAZY_COLOR=never
        echo '===GDM==='
        gdm
        echo '===GDM_STAT==='
        gdm --stat
        echo '===GDM_PATH==='
        gdm -- base.txt
    " 2>"$gdm_live_err"
)"
gdm_full_part="${gdm_live_out#*===GDM===}"
gdm_full_part="${gdm_full_part%%===GDM_STAT===*}"
gdm_stat_part="${gdm_live_out#*===GDM_STAT===}"
gdm_stat_part="${gdm_stat_part%%===GDM_PATH===*}"
gdm_path_part="${gdm_live_out#*===GDM_PATH===}"

assert_contains "$gdm_full_part" "+feat_line" "live gdm shows diff against main for modified file"
assert_contains "$gdm_full_part" "+extra_line" "live gdm shows diff against main for added file"
assert_contains "$gdm_stat_part" "base.txt" "live gdm forwards --stat flag"
assert_not_contains "$gdm_stat_part" "+feat_line" "live gdm --stat prints summary without patch lines"
assert_contains "$gdm_path_part" "+feat_line" "live gdm forwards pathspec for base.txt"
assert_not_contains "$gdm_path_part" "+extra_line" "live gdm pathspec excludes extra.txt"
assert_contains "$(cat "$gdm_live_err")" $'gd main\n  git diff main' "live gdm traces nested gd -> git diff"

gdm_master_repo="${TMP_DIR}/gdm_master_repo"
gdm_master_xdg="${TMP_DIR}/gdm_master_xdg/lazy-bashrc"
mkdir -p "$gdm_master_xdg"
printf 'LAZY_MAIN_BRANCH="master"\nLAZY_COLOR=never\n' > "${gdm_master_xdg}/config.env"

git init -b master "$gdm_master_repo" >/dev/null 2>&1
git -C "$gdm_master_repo" config user.name "Test User"
git -C "$gdm_master_repo" config user.email "test@example.com"
printf 'master_base\n' > "${gdm_master_repo}/app.txt"
git -C "$gdm_master_repo" add app.txt
git -C "$gdm_master_repo" commit -m "master base" >/dev/null 2>&1
git -C "$gdm_master_repo" checkout -b feat/gdm-master >/dev/null 2>&1
printf 'master_feat_line\n' >> "${gdm_master_repo}/app.txt"
git -C "$gdm_master_repo" add app.txt
git -C "$gdm_master_repo" commit -m "master feature" >/dev/null 2>&1

gdm_master_dr_out="${TMP_DIR}/gdm_master_dr_out.txt"
gdm_master_dr_err="${TMP_DIR}/gdm_master_dr_err.txt"
bash -c "
    cd '${gdm_master_repo}'
    unset LAZY_MAIN_BRANCH
    XDG_CONFIG_HOME='${TMP_DIR}/gdm_master_xdg' source '${REPO_DIR}/init.sh'
    dr gdm
    dr gdm --stat
" >"$gdm_master_dr_out" 2>"$gdm_master_dr_err"
assert_eq "" "$(cat "$gdm_master_dr_out")" "dr gdm with LAZY_MAIN_BRANCH=master produces no stdout"
assert_eq $'gd master\n  git diff master\ngd master --stat\n  git diff master --stat' "$(cat "$gdm_master_dr_err")" "dr gdm uses configured LAZY_MAIN_BRANCH=master and forwards args"

gdm_master_live_out="$(
    bash -c "
        cd '${gdm_master_repo}'
        unset LAZY_MAIN_BRANCH
        XDG_CONFIG_HOME='${TMP_DIR}/gdm_master_xdg' source '${REPO_DIR}/init.sh'
        echo '===MASTER_GDM==='
        gdm
        echo '===MASTER_STAT==='
        gdm --stat
    " 2>/dev/null
)"
gdm_master_full="${gdm_master_live_out#*===MASTER_GDM===}"
gdm_master_full="${gdm_master_full%%===MASTER_STAT===*}"
gdm_master_stat="${gdm_master_live_out#*===MASTER_STAT===}"
assert_contains "$gdm_master_full" "+master_feat_line" "live gdm diffs against configured LAZY_MAIN_BRANCH=master"
assert_contains "$gdm_master_stat" "app.txt" "live gdm with LAZY_MAIN_BRANCH=master forwards --stat"
assert_not_contains "$gdm_master_stat" "+master_feat_line" "live gdm --stat with master omits patch lines"

gdm_help_out="$(
    bash -c "
        source '${REPO_DIR}/init.sh'
        LAZY_COLOR=never
        lazy-help gdm
    "
)"
assert_contains "$gdm_help_out" "╭─ gdm  (git commands)" "lazy-help gdm shows git commands category"
assert_contains "$gdm_help_out" "Show git diff against the configured main branch (LAZY_MAIN_BRANCH, default: main)." "lazy-help gdm displays documentation"
assert_contains "$gdm_help_out" "aliases/git.sh" "lazy-help gdm reports aliases/git.sh source"

# 10. Test gpl, cb, and refresh.sh (both sourced and executed)
refresh_work="${TMP_DIR}/refresh_work"
refresh_bare="${TMP_DIR}/refresh_bare.git"
refresh_repo="${refresh_work}/lazy-bashrc"
mkdir -p "$refresh_work"
git init --bare -b main "$refresh_bare" >/dev/null 2>&1
git clone "$refresh_bare" "$refresh_repo" >/dev/null 2>&1
git -C "$refresh_repo" config user.name "Test User"
git -C "$refresh_repo" config user.email "test@example.com"

cp "${REPO_DIR}/init.sh" "${REPO_DIR}/refresh.sh" "${REPO_DIR}/config.env.example" "$refresh_repo/"
cp -r "${REPO_DIR}/lib" "${REPO_DIR}/aliases" "${REPO_DIR}/functions" "$refresh_repo/"
chmod +x "${refresh_repo}/init.sh" "${refresh_repo}/refresh.sh"
printf 'LAZY_WORK_DIR=%q\nLAZY_COLOR=never\n' "$refresh_work" > "${refresh_repo}/config.env"

git -C "$refresh_repo" add -A
git -C "$refresh_repo" commit -m "initial lazy-bashrc" >/dev/null 2>&1
git -C "$refresh_repo" push -u origin main >/dev/null 2>&1

# Push a new commit from a second clone so main is behind origin/main
refresh_other="${TMP_DIR}/refresh_other"
git clone "$refresh_bare" "$refresh_other" >/dev/null 2>&1
git -C "$refresh_other" config user.name "Test User"
git -C "$refresh_other" config user.email "test@example.com"
printf '\nlazy_alias test_new_alias echo refreshed\n' >> "${refresh_other}/aliases/git.sh"
git -C "$refresh_other" add aliases/git.sh
git -C "$refresh_other" commit -m "add test_new_alias" >/dev/null 2>&1
git -C "$refresh_other" push origin main >/dev/null 2>&1

# Put refresh_repo on a feature branch before running source ./refresh.sh from TMP_DIR
git -C "$refresh_repo" checkout -b feat/old-topic >/dev/null 2>&1
refresh_rc="${TMP_DIR}/refresh_bashrc"
printf 'source %q\n' "${refresh_repo}/init.sh" > "$refresh_rc"

refresh_out="$(
    bash --norc -i -c "
        cd '${TMP_DIR}'
        source '${refresh_repo}/refresh.sh' --rc '${refresh_rc}'
        [[ \$- == *e* ]] && echo 'REFRESH_SETE_LEAK' || echo 'REFRESH_SETE_OK'
        echo \"REFRESH_PWD=\${PWD}\"
        echo \"REFRESH_BRANCH=\$(git branch --show-current)\"
        declare -F test_new_alias >/dev/null && echo 'NEW_ALIAS_LOADED'
    " 2>/dev/null
)"

assert_contains "$refresh_out" "REFRESH_SETE_OK" "sourcing refresh.sh does not leak set -e"
assert_contains "$refresh_out" "REFRESH_PWD=${refresh_repo}" "refresh.sh moves PWD via cb to lazy-bashrc repo"
assert_contains "$refresh_out" "REFRESH_BRANCH=main" "refresh.sh checks out main via gcom"
assert_contains "$refresh_out" "NEW_ALIAS_LOADED" "refresh.sh pulls via gpl and reloads commands into current shell"

# Also verify executing ./refresh.sh in a subshell prints reload notice and exits 0
sub_refresh_out="$("${refresh_repo}/refresh.sh" 2>/dev/null)"
assert_contains "$sub_refresh_out" "source ~/.bashrc" "executed refresh.sh prints reload reminder"

# 10b. Test refresh() function (dr refresh + live refresh pulling another new commit & reloading)
printf '\nlazy_alias test_refresh_fn_alias echo refreshed_via_fn\n' >> "${refresh_other}/aliases/git.sh"
git -C "$refresh_other" add aliases/git.sh
git -C "$refresh_other" commit -m "add test_refresh_fn_alias" >/dev/null 2>&1
git -C "$refresh_other" push origin main >/dev/null 2>&1
git -C "$refresh_repo" checkout -b feat/another-topic >/dev/null 2>&1
chmod -x "${refresh_repo}/refresh.sh"

refresh_dr_err="${TMP_DIR}/refresh_dr_err.txt"
bash --norc -i -c "
    source '${refresh_repo}/init.sh'
    LAZY_COLOR=never
    dr refresh '${refresh_rc}'
" >/dev/null 2>"$refresh_dr_err"
assert_eq "no" "$([[ -x "${refresh_repo}/refresh.sh" ]] && echo yes || echo no)" "dr refresh does not mutate permissions on refresh.sh"
assert_contains "$(cat "$refresh_dr_err")" "chmod +x ${refresh_repo}/refresh.sh" "dr refresh traces chmod +x when refresh.sh is not executable"
assert_contains "$(cat "$refresh_dr_err")" "bash ${refresh_repo}/refresh.sh --quiet" "dr refresh traces bash fallback when refresh.sh is not executable"

# Verify live refresh still succeeds via bash fallback even when chmod fails
mkdir -p "${TMP_DIR}/no_chmod_bin"
printf '#!/usr/bin/env bash\nexit 1\n' > "${TMP_DIR}/no_chmod_bin/chmod"
chmod +x "${TMP_DIR}/no_chmod_bin/chmod"
refresh_fallback_err="${TMP_DIR}/refresh_fallback_err.txt"
refresh_fallback_out="$(
    PATH="${TMP_DIR}/no_chmod_bin:${PATH}" bash --norc -i -c "
        source '${refresh_repo}/init.sh'
        LAZY_COLOR=never
        refresh '${refresh_rc}'
        echo \"FALLBACK_BRANCH=\$(git -C '${refresh_repo}' branch --show-current)\"
        declare -F test_refresh_fn_alias >/dev/null && echo 'FALLBACK_ALIAS_LOADED'
    " 2>"$refresh_fallback_err"
)"
assert_contains "$refresh_fallback_out" "FALLBACK_BRANCH=main" "refresh updates repo via bash fallback when chmod fails"
assert_contains "$refresh_fallback_out" "FALLBACK_ALIAS_LOADED" "refresh reloads aliases via bash fallback when chmod fails"
assert_contains "$(cat "$refresh_fallback_err")" "bash ${refresh_repo}/refresh.sh --quiet" "refresh executes bash fallback when refresh.sh cannot be chmodded"

# Now verify live refresh restores +x when chmod succeeds
git -C "$refresh_repo" checkout -b feat/yet-another-topic >/dev/null 2>&1
refresh_fn_out="$(
    bash --norc -i -c "
        source '${refresh_repo}/init.sh'
        refresh '${refresh_rc}'
        echo \"FN_BRANCH=\$(git -C '${refresh_repo}' branch --show-current)\"
        declare -F test_refresh_fn_alias >/dev/null && echo 'FN_NEW_ALIAS_LOADED'
    " 2>/dev/null
)"
assert_contains "$refresh_fn_out" "FN_BRANCH=main" "refresh function updates repo to main"
assert_contains "$refresh_fn_out" "FN_NEW_ALIAS_LOADED" "refresh function sources rc and loads new commands"
assert_eq "yes" "$([[ -x "${refresh_repo}/refresh.sh" ]] && echo yes || echo no)" "refresh restores +x on refresh.sh when missing"

# 11. Test c / cc / ccc / cccc directory-up shortcuts (dr + live PWD changes)
deep_dir="${TMP_DIR}/1/2/3/4/5/6/7"
mkdir -p "$deep_dir"
c_out="${TMP_DIR}/c_out.txt"
c_err="${TMP_DIR}/c_err.txt"
bash -c "
    cd '${deep_dir}'
    source '${REPO_DIR}/init.sh'
    LAZY_COLOR=never
    dr cccc
    echo \"PWD_AFTER_DR=\${PWD}\"
    c
    echo \"PWD_AFTER_C=\${PWD}\"
    cc
    echo \"PWD_AFTER_CC=\${PWD}\"
    cccc
    echo \"PWD_AFTER_CCCC=\${PWD}\"
" >"$c_out" 2>"$c_err"

c_out_content="$(cat "$c_out")"
assert_contains "$c_out_content" "PWD_AFTER_DR=${deep_dir}" "dr cccc does not change PWD"
assert_contains "$c_out_content" "PWD_AFTER_C=${TMP_DIR}/1/2/3/4/5/6" "c moves up 1 directory"
assert_contains "$c_out_content" "PWD_AFTER_CC=${TMP_DIR}/1/2/3/4" "cc moves up 2 directories"
assert_contains "$c_out_content" "PWD_AFTER_CCCC=${TMP_DIR}" "cccc moves up 4 directories"
assert_eq $'cd ../../../..\ncd ..\ncd ../..\ncd ../../../..' "$(cat "$c_err")" "c/cc/cccc print exact cd traces"
c16_out="$(bash -c "source '${REPO_DIR}/init.sh'; declare -F cccccccccccccccc >/dev/null && echo OK" 2>/dev/null)"
assert_eq "OK" "$c16_out" "16-level directory-up shortcut defined by default"

# 12. Test b (cd -) shortcut (dr + live previous-directory switching)
b_dir_a="${TMP_DIR}/dir_a"
b_dir_b="${TMP_DIR}/dir_b"
mkdir -p "$b_dir_a" "$b_dir_b"
b_out="${TMP_DIR}/b_out.txt"
b_err="${TMP_DIR}/b_err.txt"
bash -c "
    source '${REPO_DIR}/init.sh'
    LAZY_COLOR=never
    cd '${b_dir_a}'
    cd '${b_dir_b}'
    dr b
    echo \"PWD_AFTER_DR=\${PWD}\"
    b >/dev/null
    echo \"PWD_AFTER_B1=\${PWD}\"
    b >/dev/null
    echo \"PWD_AFTER_B2=\${PWD}\"
" >"$b_out" 2>"$b_err"

b_out_content="$(cat "$b_out")"
assert_contains "$b_out_content" "PWD_AFTER_DR=${b_dir_b}" "dr b does not change PWD"
assert_contains "$b_out_content" "PWD_AFTER_B1=${b_dir_a}" "b switches back to previous dir"
assert_contains "$b_out_content" "PWD_AFTER_B2=${b_dir_b}" "b toggles back again"
assert_eq $'cd -\ncd -\ncd -' "$(cat "$b_err")" "b prints cd - trace"

# 13. Test sus (sudo su) alias (dr + live mock sudo)
: > "$MOCK_LOG"
sus_err="${TMP_DIR}/sus_err.txt"
PATH="${TMP_DIR}/bin:${PATH}" bash -c "
    source '${REPO_DIR}/init.sh'
    LAZY_COLOR=never
    dr sus
    sus -
" >/dev/null 2>"$sus_err"

assert_eq $'sudo su\nsudo su -' "$(cat "$sus_err")" "sus prints sudo su traces"
assert_eq "sudo su -" "$(cat "$MOCK_LOG")" "dr sus skips sudo while live sus executes it"

# 14. Test log_color, LAZY_COLOR_* constants, and log_<color> helpers
log_err="${TMP_DIR}/log_err.txt"
bash -c "
    source '${REPO_DIR}/init.sh'
    LAZY_COLOR=always
    log_red 'error msg'
    log_green 'ok msg'
    log_color blue 'hello blue'
    log_color \"\$LAZY_COLOR_CYAN\" 'raw cyan'
    LAZY_COLOR_CODE='yellow'
    dr echo trace-yellow
" >/dev/null 2>"$log_err"

expected_log_err=$'\033[1;31merror msg\033[0m\n\033[1;32mok msg\033[0m\n\033[1;34mhello blue\033[0m\n\033[1;36mraw cyan\033[0m\n\033[1;33mecho trace-yellow\033[0m'
assert_eq "$expected_log_err" "$(cat "$log_err")" "log_color and log_<color> emit expected ANSI sequences"

log_plain_err="${TMP_DIR}/log_plain_err.txt"
bash -c "
    source '${REPO_DIR}/init.sh'
    LAZY_COLOR=never
    log_red 'plain error'
    log_blue 'plain blue'
" >/dev/null 2>"$log_plain_err"
assert_eq $'plain error\nplain blue' "$(cat "$log_plain_err")" "log_<color> strips ANSI when LAZY_COLOR=never"

# 15. Test validate confirmation helper
val_err="${TMP_DIR}/val_err.txt"
val_out="$(
    bash -c "
        source '${REPO_DIR}/init.sh'
        LAZY_COLOR=never
        validate 'delete temp files' <<< 'y' && echo 'YES1' || echo 'NO1'
        validate 'drop table?' <<< 'YES' && echo 'YES2' || echo 'NO2'
        validate 'force push' <<< 'n' && echo 'YES3' || echo 'NO3'
        validate <<< '' && echo 'YES4' || echo 'NO4'
    " 2>"$val_err"
)"
assert_eq $'YES1\nYES2\nNO3\nNO4' "$val_out" "validate returns 0 for y/YES and 1 for n/empty"
assert_eq "are you sure? delete temp files? [y/n] are you sure? drop table? [y/n] are you sure? force push? [y/n] are you sure? [y/n] " "$(cat "$val_err")" "validate formats prompt cleanly on stderr"

# 15b. Test lazy_prompt styled prompt helper (plain, ANSI colored, NO_COLOR, args, blank rejection)
prompt_plain_err="${TMP_DIR}/prompt_plain_err.txt"
prompt_plain_out="$(
    bash -c "
        source '${REPO_DIR}/init.sh'
        LAZY_COLOR=never
        lazy_prompt 'commit message' <<< '  hello world  ' && echo \"P1=\$_LAZY_PROMPT_VAL\"
        lazy_prompt 'commit message' inline msg && echo \"P2=\$_LAZY_PROMPT_VAL\"
        lazy_prompt 'commit message' <<< '   ' && echo 'P3=ok' || echo 'P3=rejected'
    " 2>"$prompt_plain_err"
)"
assert_eq $'P1=hello world\nP2=inline msg\nP3=rejected' "$prompt_plain_out" "lazy_prompt trims input, accepts inline args, and rejects blank input"
assert_eq $'╭─ commit message\n╰─› ╭─ commit message\n╰─› ' "$(cat "$prompt_plain_err")" "lazy_prompt formats clean ╭─/╰─› prompt when LAZY_COLOR=never"

prompt_color_err="${TMP_DIR}/prompt_color_err.txt"
bash -c "
    source '${REPO_DIR}/init.sh'
    LAZY_COLOR=always
    lazy_prompt 'commit message' <<< 'colored' >/dev/null
" 2>"$prompt_color_err"
assert_eq $'\033[0;90m╭─ \033[1;36mcommit message\033[0m\n\033[0;90m╰─\033[1;35m› \033[0m' "$(cat "$prompt_color_err")" "lazy_prompt emits styled ANSI colors when LAZY_COLOR=always"

prompt_nocolor_err="${TMP_DIR}/prompt_nocolor_err.txt"
bash -c "
    source '${REPO_DIR}/init.sh'
    LAZY_COLOR=always
    NO_COLOR=1
    lazy_prompt 'branch name' <<< 'topic' >/dev/null
" 2>"$prompt_nocolor_err"
assert_eq $'╭─ branch name\n╰─› ' "$(cat "$prompt_nocolor_err")" "lazy_prompt strips ANSI colors when NO_COLOR=1"

# 16. Test mcdir, cd_and_ls/cnl, fuzzy_cd/fcd, fuzzy_cp/fcp, am_root, own/ownr, plz, compc*/runc*/vimc
nav2_dir="${TMP_DIR}/nav2"
mkdir -p "${nav2_dir}/alpha/sub" "${nav2_dir}/beta"
printf 'hello\n' > "${nav2_dir}/file1.txt"
printf 'world\n' > "${nav2_dir}/file2.txt"

nav2_out="${TMP_DIR}/nav2_out.txt"
nav2_err="${TMP_DIR}/nav2_err.txt"
cat > "${TMP_DIR}/fzf_bin/fzf" <<'EOF'
#!/usr/bin/env bash
grep -E 'alpha/sub|file[12]\.txt'
EOF
chmod +x "${TMP_DIR}/fzf_bin/fzf"

PATH="${TMP_DIR}/fzf_bin:${PATH}" bash -c "
    cd '${nav2_dir}'
    source '${REPO_DIR}/init.sh'
    LAZY_COLOR=never
    dr mcdir created_dir
    echo \"EXISTS_AFTER_DR=\$([[ -d created_dir ]] && echo yes || echo no)\"
    mcdir created_dir
    echo \"PWD_AFTER_MCDIR=\${PWD}\"
    cnl '${nav2_dir}/alpha'
    cd '${nav2_dir}'
    dr fcp
    echo \"GOCHA_AFTER_DR=\$([[ -d gocha ]] && echo yes || echo no)\"
    fcp
    fcd
    echo \"PWD_AFTER_FCD=\${PWD}\"
" >"$nav2_out" 2>"$nav2_err"

nav2_out_c="$(cat "$nav2_out")"
assert_contains "$nav2_out_c" "EXISTS_AFTER_DR=no" "dr mcdir does not create dir"
assert_contains "$nav2_out_c" "PWD_AFTER_MCDIR=${nav2_dir}/created_dir" "mcdir creates and enters dir"
assert_contains "$nav2_out_c" "sub" "cnl lists target directory contents"
assert_contains "$nav2_out_c" "GOCHA_AFTER_DR=no" "dr fcp does not create ./gocha"
assert_eq "yes" "$([[ -f "${nav2_dir}/gocha/file1.txt" && -f "${nav2_dir}/gocha/file2.txt" ]] && echo yes || echo no)" "fcp copies selected files into ./gocha/"
assert_contains "$nav2_out_c" "PWD_AFTER_FCD=${nav2_dir}/alpha/sub" "fcd changes into fzf-selected dir"
assert_contains "$(cat "$nav2_err")" $'fuzzy_cd\n  cd alpha/sub' "fcd traces fuzzy_cd -> cd"

# Test am_root, own/ownr, plz
mkdir -p "${TMP_DIR}/sys_bin"
cat > "${TMP_DIR}/sys_bin/whoami" <<'EOF'
#!/usr/bin/env bash
echo "${MOCK_WHOAMI:-d8ug}"
EOF
chmod +x "${TMP_DIR}/sys_bin/whoami"

: > "$MOCK_LOG"
sys_out="$(
    PATH="${TMP_DIR}/bin:${TMP_DIR}/sys_bin:${PATH}" bash --norc -i -c "
        set -o history
        LAZY_PS1_ENABLE=0 source '${REPO_DIR}/init.sh'
        LAZY_COLOR=never
        export MOCK_WHOAMI=d8ug
        am_root && echo 'ROOT1=yes' || echo 'ROOT1=no'
        export MOCK_WHOAMI=root
        am_root && echo 'ROOT2=yes' || echo 'ROOT2=no'
        export MOCK_WHOAMI=d8ug
        dr own '${nav2_dir}/file1.txt'
        own '${nav2_dir}/file1.txt' >/dev/null
        ownr '${nav2_dir}/alpha' >/dev/null
        history -s 'apt update'
        dr plz
        plz >/dev/null
    " 2>"${TMP_DIR}/sys_err.txt"
)"
me="$(id -un):$(id -gn)"
assert_contains "$sys_out" "ROOT1=no" "am_root returns false when not root"
assert_contains "$sys_out" "ROOT2=yes" "am_root returns true when whoami is root"
assert_eq $'sudo chown '"${me}"$' '"${nav2_dir}"$'/file1.txt\nsudo chown -R '"${me}"$' '"${nav2_dir}"$'/alpha\nsudo bash -c source '"${REPO_DIR}"$'/init.sh && apt update' "$(cat "$MOCK_LOG")" "own, ownr, and plz invoke sudo cleanly"
assert_contains "$(cat "${TMP_DIR}/sys_err.txt")" 'sudo bash -c source\ ' "dr plz traces sudo bash -c with previous command"

# Verify plz payload actually loads lazy-bashrc functions inside bash -c (e.g. c and gcom)
plz_exec_out="$(
    bash --norc -i -c "
        set -o history
        LAZY_PS1_ENABLE=0 source '${REPO_DIR}/init.sh'
        LAZY_COLOR=never
        sudo() { \"\$@\"; }
        history -s 'c'
        plz >/dev/null 2>&1 && echo 'PLZ_C_OK'
        history -s 'dr gcom'
        plz 2>&1
    "
)"
assert_contains "$plz_exec_out" "PLZ_C_OK" "plz runs lazy-bashrc function c without command not found"
assert_contains "$plz_exec_out" "git checkout main" "plz runs lazy-bashrc functions inside root bash shell"

# Test compc, compcd, runc, srunc, runcd, vimc
cdev_dir="${TMP_DIR}/cdev"
mkdir -p "$cdev_dir" "${TMP_DIR}/c_bin"
cat > "${TMP_DIR}/c_bin/gcc" <<EOF
#!/usr/bin/env bash
printf 'gcc %s\n' "\$*" >> "${MOCK_LOG}"
cat > ./mybin <<'BIN'
#!/usr/bin/env bash
echo "MYBIN_RAN"
BIN
EOF
cat > "${TMP_DIR}/c_bin/vim" <<EOF
#!/usr/bin/env bash
printf 'vim %s\n' "\$*" >> "${MOCK_LOG}"
EOF
chmod +x "${TMP_DIR}/c_bin/gcc" "${TMP_DIR}/c_bin/vim"

: > "$MOCK_LOG"
cdev_out="$(
    PATH="${TMP_DIR}/c_bin:${TMP_DIR}/bin:${PATH}" bash -c "
        cd '${cdev_dir}'
        source '${REPO_DIR}/init.sh'
        LAZY_COLOR=never
        dr vimc hello
        echo \"VIMC_AFTER_DR=\$([[ -e hello.c ]] && echo yes || echo no)\"
        vimc hello
        runc hello.c
        srunc hello.c >/dev/null
        runcd hello.c
    " 2>"${TMP_DIR}/cdev_err.txt"
)"
assert_contains "$cdev_out" "VIMC_AFTER_DR=no" "dr vimc does not create hello.c"
assert_contains "$(cat "${cdev_dir}/hello.c")" "int main(int argc, char *argv[])" "vimc creates formatted C main skeleton"
assert_contains "$cdev_out" "MYBIN_RAN" "runc and runcd execute ./mybin"
assert_eq "yes" "$([[ -x "${cdev_dir}/mybin" && -r "${cdev_dir}/mybin" ]] && echo yes || echo no)" "compc sets readable + executable permissions on ./mybin"
mock_c_log="$(cat "$MOCK_LOG")"
assert_contains "$mock_c_log" "vim hello.c" "vimc opens file in vim"
assert_contains "$mock_c_log" "gcc -Werror -Wall -o ./mybin hello.c" "compc compiles with -Werror -Wall"
assert_contains "$mock_c_log" "sudo ./mybin" "srunc runs ./mybin with sudo"
assert_contains "$mock_c_log" "gcc -o ./mybin hello.c" "compcd compiles without -Werror -Wall"

# 17. Test Ctrl+R fzf history key binding in interactive shell
if command -v fzf >/dev/null 2>&1; then
    ctrl_r_bind="$(
        bash --norc -i -c "
            source '${REPO_DIR}/init.sh'
            bind -X | grep -F '\\C-r'
        " 2>/dev/null || true
    )"
    assert_contains "$ctrl_r_bind" "__fzf_history__" "Ctrl+R is bound to fzf history search in interactive shells"
fi

# 18. Test custom PS1 prompt (user@host, cwd, git branch, dirty *, non-zero exit code)
ps1_out="$(
    bash --norc -i -c "
        cd '${git_work}'
        NO_COLOR=1 source '${REPO_DIR}/init.sh'
        echo \"CLEAN_PS1=\$PS1\"
        printf 'dirty\n' >> '${git_work}/tracked.txt'
        (exit 42); NO_COLOR=1 _lazy_update_ps1
        echo \"DIRTY_ERR_PS1=\$PS1\"
        git checkout -- tracked.txt
    " 2>/dev/null
)"
assert_contains "$ps1_out" 'CLEAN_PS1=╭─\u@\h \w (feat/amend-push)\n╰─\$ ' "PS1 includes user@host, cwd, and clean git branch"
assert_contains "$ps1_out" 'DIRTY_ERR_PS1=╭─\u@\h \w (feat/amend-push*)\n╰─[42]\$ ' "PS1 marks dirty branch with * and shows non-zero exit status"

# 19. Test lhelp (direct lookup, project categories like twitter.bashrc, mock fzf navigation + back, missing fzf, reload idempotency)
lhelp_proj_dir="${TMP_DIR}/lhelp_projects"
lhelp_xdg="${TMP_DIR}/lhelp_xdg/lazy-bashrc"
mkdir -p "$lhelp_proj_dir" "$lhelp_xdg"
printf 'LAZY_PROJECTS_DIR=%q\nLAZY_COLOR=never\n' "$lhelp_proj_dir" > "${lhelp_xdg}/config.env"

cat > "${lhelp_proj_dir}/twitter.bashrc" <<'EOF'
lazy_alias tws echo tweet-short

# Post a status update to Twitter.
# Usage: tw_post <text>
tw_post() {
    lazy_run echo "tweet:$*"
}
EOF

# 19a. Direct lookup works without fzf and includes builtin + project commands
lhelp_direct_out="$(
    PATH="${TMP_DIR}/no_fzf_bin" XDG_CONFIG_HOME="${TMP_DIR}/lhelp_xdg" bash -c "
        source '${REPO_DIR}/init.sh'
        echo '===GCO==='
        lazy-help gco
        echo '===LHLP==='
        lhlp gco
        echo '===MN==='
        mn gco
        echo '===GCOB==='
        lhelp gcob
        echo '===TW_POST==='
        lhelp tw_post
        echo '===AM_ROOT==='
        lhelp am_root
        echo '===CATS==='
        printf '%s\n' \"\${_LAZY_CATEGORIES[@]}\"
        echo '===RELOAD==='
        source '${REPO_DIR}/init.sh'
        mn tw_post >/dev/null && echo 'RELOAD_OK'
    " 2>/dev/null
)"
assert_contains "$lhelp_direct_out" "╭─ gco  (git commands)" "lazy-help gco shows git commands category"
assert_contains "$lhelp_direct_out" "Expands to: git checkout" "lazy-help gco shows alias expansion"
lhlp_part="${lhelp_direct_out#*===LHLP===}"
lhlp_part="${lhlp_part%%===MN===*}"
mn_part="${lhelp_direct_out#*===MN===}"
mn_part="${mn_part%%===GCOB===*}"
cats_part="${lhelp_direct_out#*===CATS===}"
cats_part="${cats_part%%===RELOAD===*}"
assert_contains "$lhlp_part" "╭─ gco  (git commands)" "lhlp alias forwards to lazy-help"
assert_contains "$mn_part" "╭─ gco  (git commands)" "mn alias forwards to lazy-help"
assert_not_contains "$cats_part" "help commands" "lazy-help and its aliases stay under core commands"
assert_contains "$lhelp_direct_out" "Create and check out a new branch; prompts if no name is given." "lhelp gcob extracts comment docs"
assert_contains "$lhelp_direct_out" "╭─ tw_post  (twitter.bashrc commands)" "lhelp discovers twitter.bashrc commands category"
assert_contains "$lhelp_direct_out" "Post a status update to Twitter." "lhelp extracts multi-line docs from project bashrc"
assert_contains "$lhelp_direct_out" "Usage: tw_post <text>" "lhelp preserves second doc line from project bashrc"
assert_contains "$lhelp_direct_out" "╭─ am_root  (system commands)" "lhelp discovers unregistered public functions like am_root"
assert_contains "$lhelp_direct_out" "RELOAD_OK" "lazy-help metadata stays intact after re-sourcing init.sh"

lhelp_err="$(
    PATH="${TMP_DIR}/no_fzf_bin" XDG_CONFIG_HOME="${TMP_DIR}/lhelp_xdg" bash -c "
        source '${REPO_DIR}/init.sh'
        lazy-help nonexistent_cmd 2>&1 || true
        mn 2>&1 || true
    "
)"
assert_contains "$lhelp_err" "lazy-help: unknown command or category: nonexistent_cmd" "lazy-help reports unknown command clearly"
assert_contains "$lhelp_err" "lazy-help: fzf is required for interactive navigation" "lazy-help reports missing fzf in interactive mode"

# 19b. Interactive lhelp flow via mock fzf: Category -> Commands -> __BACK__ -> Category -> Command docs
lhelp_fzf_bin="${TMP_DIR}/lhelp_fzf_bin"
lhelp_fzf_state="${TMP_DIR}/lhelp_fzf_step"
printf '0\n' > "$lhelp_fzf_state"
mkdir -p "$lhelp_fzf_bin"
cat > "${lhelp_fzf_bin}/fzf" <<EOF
#!/usr/bin/env bash
[[ "\${1:-}" == "--version" ]] && { echo "0.67.0 (mock)"; exit 0; }
step=\$(cat "${lhelp_fzf_state}")
echo \$(( step + 1 )) > "${lhelp_fzf_state}"
cat > "${TMP_DIR}/fzf_input_\${step}.txt"
case "\$step" in
    0) grep -m1 'git commands' "${TMP_DIR}/fzf_input_\${step}.txt" ;;
    1) echo '__BACK__' ;;
    2) grep -m1 'twitter.bashrc commands' "${TMP_DIR}/fzf_input_\${step}.txt" ;;
    3) grep -m1 '^tw_post' "${TMP_DIR}/fzf_input_\${step}.txt" ;;
    *) exit 130 ;;
esac
EOF
chmod +x "${lhelp_fzf_bin}/fzf"

lhelp_nav_out="$(
    PATH="${lhelp_fzf_bin}:${PATH}" XDG_CONFIG_HOME="${TMP_DIR}/lhelp_xdg" bash -c "
        source '${REPO_DIR}/init.sh'
        lhelp
    " 2>/dev/null
)"
assert_contains "$(cat "${TMP_DIR}/fzf_input_0.txt")" "navigation commands" "lhelp category menu lists navigation commands"
assert_contains "$(cat "${TMP_DIR}/fzf_input_0.txt")" "git commands" "lhelp category menu lists git commands"
assert_contains "$(cat "${TMP_DIR}/fzf_input_0.txt")" "twitter.bashrc commands" "lhelp category menu lists twitter.bashrc commands"
assert_contains "$(cat "${TMP_DIR}/fzf_input_1.txt")" $'gco\t' "opening git commands lists gco"
assert_contains "$(cat "${TMP_DIR}/fzf_input_2.txt")" "twitter.bashrc commands" "__BACK__ returns from git commands to categories"
assert_contains "$lhelp_nav_out" "╭─ tw_post  (twitter.bashrc commands)" "selecting tw_post opens its documentation card"
assert_contains "$lhelp_nav_out" "Post a status update to Twitter." "opened doc card displays tw_post docs"

# 19c. Real fzf PTY check when fzf & python3 are available: Enter category -> Backspace returns -> Esc exits 0
if command -v fzf >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1; then
    lhelp_pty_out="$(
        timeout 6 python3 -c "
import pty, os, time, select, struct, fcntl, termios
pid, fd = pty.fork()
if pid == 0:
    os.environ['XDG_CONFIG_HOME'] = '${TMP_DIR}/lhelp_xdg'
    os.execvp('bash', ['bash', '-c', 'source \"${REPO_DIR}/init.sh\"; lhelp; echo PTY_LHELP_RC=\$?'])
else:
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack('HHHH', 40, 120, 0, 0))
    def wait_for(needle, t=2.0):
        end = time.time() + t
        buf = b''
        while time.time() < end:
            r, _, _ = select.select([fd], [], [], 0.1)
            if r:
                try:
                    d = os.read(fd, 4096)
                    if not d: break
                    if b'\\x1b[6n' in d: os.write(fd, b'\\x1b[1;1R')
                    buf += d
                    if needle in buf: return buf
                except OSError:
                    break
        return buf
    b1 = wait_for(b'Select a category')
    time.sleep(0.15)
    os.write(fd, b'git\\r')
    b2 = wait_for(b'Enter: read docs')
    time.sleep(0.15)
    os.write(fd, b'\\x7f')
    b3 = wait_for(b'Select a category')
    time.sleep(0.15)
    os.write(fd, b'\\x1b')
    b4 = wait_for(b'PTY_LHELP_RC=')
    os.close(fd)
    os.waitpid(pid, 0)
    print('PTY_OPEN_CAT=', b'Enter: read docs' in b2)
    print('PTY_BACKSPACE=', b'Select a category' in b3)
    print('PTY_EXIT=', b'PTY_LHELP_RC=0' in b4)
" 2>/dev/null || true
    )"
    assert_contains "$lhelp_pty_out" "PTY_OPEN_CAT= True" "real fzf PTY opens git commands category"
    assert_contains "$lhelp_pty_out" "PTY_BACKSPACE= True" "real fzf PTY Backspace on empty query returns to categories"
    assert_contains "$lhelp_pty_out" "PTY_EXIT= True" "real fzf PTY Esc exits lhelp cleanly"
fi

# 19d. Legacy fzf (< 0.45, e.g. 0.29.0 from apt) compatibility: avoids transform/become and uses --expect=esc,left
legacy_fzf_bin="${TMP_DIR}/legacy_fzf_bin"
legacy_fzf_state="${TMP_DIR}/legacy_fzf_step"
legacy_fzf_args="${TMP_DIR}/legacy_fzf_args.log"
printf '0\n' > "$legacy_fzf_state"
: > "$legacy_fzf_args"
mkdir -p "$legacy_fzf_bin"
cat > "${legacy_fzf_bin}/fzf" <<EOF
#!/usr/bin/env bash
[[ "\${1:-}" == "--version" ]] && { echo "0.29.0 (debian)"; exit 0; }
printf '%s\n' "\$*" >> "${legacy_fzf_args}"
if [[ "\$*" == *transform* || "\$*" == *become* || "\$*" == *border=rounded* || "\$*" == *layout=reverse* ]]; then
    printf 'unknown action/option in legacy fzf: %s\n' "\$*" >&2
    exit 2
fi
step=\$(cat "${legacy_fzf_state}")
echo \$(( step + 1 )) > "${legacy_fzf_state}"
cat > "${TMP_DIR}/legacy_input_\${step}.txt"
case "\$step" in
    0) grep -m1 'git commands' "${TMP_DIR}/legacy_input_\${step}.txt" ;;
    1) echo 'esc' ;;
    2) grep -m1 'git commands' "${TMP_DIR}/legacy_input_\${step}.txt" ;;
    3) printf '\n'; grep -m1 \$'^gco\t' "${TMP_DIR}/legacy_input_\${step}.txt" ;;
    *) exit 130 ;;
esac
EOF
chmod +x "${legacy_fzf_bin}/fzf"

legacy_nav_out="$(
    PATH="${legacy_fzf_bin}:${PATH}" XDG_CONFIG_HOME="${TMP_DIR}/lhelp_xdg" bash -c "
        source '${REPO_DIR}/init.sh'
        lazy-help
    " 2>"${TMP_DIR}/legacy_err.txt"
)"
assert_eq "" "$(cat "${TMP_DIR}/legacy_err.txt")" "legacy fzf 0.29.0 runs without unsupported option/action errors"
assert_contains "$(cat "$legacy_fzf_args")" "--expect=esc,left" "legacy fzf uses --expect=esc,left for going back"
assert_contains "$legacy_nav_out" "╭─ gco  (git commands)" "legacy fzf opens selected command docs cleanly"

# 20. Test AI CLI aliases and account helpers (cld, cldd, agyd, agyli, agylo, agyst, agyuse, agysw)
ai_bin="${TMP_DIR}/ai_bin"
ai_log="${TMP_DIR}/ai_calls.log"
mkdir -p "$ai_bin"
: > "$ai_log"

cat > "${ai_bin}/claude" <<EOF
#!/usr/bin/env bash
printf 'claude' >> "${ai_log}"
for a in "\$@"; do printf ' [%s]' "\$a" >> "${ai_log}"; done
printf '\n' >> "${ai_log}"
printf 'MOCK_CLAUDE_OUT:%s\n' "\$*"
EOF

cat > "${ai_bin}/agy" <<EOF
#!/usr/bin/env bash
printf 'agy' >> "${ai_log}"
for a in "\$@"; do printf ' [%s]' "\$a" >> "${ai_log}"; done
printf '\n' >> "${ai_log}"
if [[ "\${MOCK_AGY_FAIL_ON:-}" == "logout" && "\${1:-}" == "logout" ]]; then
    exit 1
fi
if [[ "\${MOCK_AGY_FAIL_ON:-}" == "login" && "\${1:-}" == "login" && "\${2:-}" != "--status" ]]; then
    exit 1
fi
if [[ "\${MOCK_AGY_FAIL_ON:-}" == "status" && "\${1:-}" == "login" && "\${2:-}" == "--status" ]]; then
    exit 1
fi
printf 'MOCK_AGY_OUT:%s\n' "\$*"
EOF

chmod +x "${ai_bin}/claude" "${ai_bin}/agy"

ai_dr_out="${TMP_DIR}/ai_dr_out.txt"
ai_dr_err="${TMP_DIR}/ai_dr_err.txt"
agysw_alias_out="$(
    bash -c "
        shopt -s expand_aliases
        alias agysw='echo old_agysw'
        source '${REPO_DIR}/init.sh'
        alias agysw >/dev/null 2>&1 && echo 'AGYSW_ALIAS_STILL_SET' || echo 'AGYSW_ALIAS_CLEARED'
        declare -F agysw >/dev/null && echo 'AGYSW_FN_OK'
    " 2>/dev/null
)"
assert_eq $'AGYSW_ALIAS_CLEARED\nAGYSW_FN_OK' "$agysw_alias_out" "init.sh clears pre-existing agysw alias with expand_aliases enabled and defines agysw function"

PATH="${ai_bin}:${PATH}" bash -c "
    source '${REPO_DIR}/init.sh'
    LAZY_COLOR=never
    dr cld
    dr cldd -p 'hello world'
    dr agyd --help
    dr agyli --no-browser
    dr agylo
    dr agyst
    dr agyuse --json
    dr agysw --no-browser
" >"$ai_dr_out" 2>"$ai_dr_err"

assert_eq "" "$(cat "$ai_dr_out")" "dr AI commands produce no stdout"
assert_eq "" "$(cat "$ai_log")" "dr AI commands do not invoke underlying binaries"
expected_ai_dr_err=$'claude\nclaude --dangerously-skip-permissions -p hello\\ world\nagy --dangerously-skip-permissions --help\nagy login --no-browser\nagy logout\nagy login --status\nagy usage --json\nagylo\n  agy logout\nagyli --no-browser\n  agy login --no-browser\nagyst\n  agy login --status'
assert_eq "$expected_ai_dr_err" "$(cat "$ai_dr_err")" "dr AI commands print expected traces"

ai_live_out="${TMP_DIR}/ai_live_out.txt"
ai_live_err="${TMP_DIR}/ai_live_err.txt"
PATH="${ai_bin}:${PATH}" bash -c "
    source '${REPO_DIR}/init.sh'
    LAZY_COLOR=never
    cld -p 'fix bug'
    cldd --resume
    agyd 'do stuff'
    agyli --no-browser
    agylo
    agyst
    agyuse --json
    agysw --no-browser
" >"$ai_live_out" 2>"$ai_live_err"

expected_ai_live_out=$'MOCK_CLAUDE_OUT:-p fix bug\nMOCK_CLAUDE_OUT:--dangerously-skip-permissions --resume\nMOCK_AGY_OUT:--dangerously-skip-permissions do stuff\nMOCK_AGY_OUT:login --no-browser\nMOCK_AGY_OUT:logout\nMOCK_AGY_OUT:login --status\nMOCK_AGY_OUT:usage --json\nMOCK_AGY_OUT:logout\nMOCK_AGY_OUT:login --no-browser\nMOCK_AGY_OUT:login --status'
expected_ai_live_log=$'claude [-p] [fix bug]\nclaude [--dangerously-skip-permissions] [--resume]\nagy [--dangerously-skip-permissions] [do stuff]\nagy [login] [--no-browser]\nagy [logout]\nagy [login] [--status]\nagy [usage] [--json]\nagy [logout]\nagy [login] [--no-browser]\nagy [login] [--status]'
expected_ai_live_err=$'claude -p fix\\ bug\nclaude --dangerously-skip-permissions --resume\nagy --dangerously-skip-permissions do\\ stuff\nagy login --no-browser\nagy logout\nagy login --status\nagy usage --json\nagylo\n  agy logout\nagyli --no-browser\n  agy login --no-browser\nagyst\n  agy login --status'
assert_eq "$expected_ai_live_out" "$(cat "$ai_live_out")" "live AI commands keep stdout clean"
assert_eq "$expected_ai_live_log" "$(cat "$ai_log")" "live AI commands forward arguments intact"
assert_eq "$expected_ai_live_err" "$(cat "$ai_live_err")" "live AI commands print expected traces"

# 20b. Test no-argument agysw (dr + live) forwards no stray arguments
: > "$ai_log"
agysw_noarg_dr_out="${TMP_DIR}/agysw_noarg_dr_out.txt"
agysw_noarg_dr_err="${TMP_DIR}/agysw_noarg_dr_err.txt"
PATH="${ai_bin}:${PATH}" bash -c "
    source '${REPO_DIR}/init.sh'
    LAZY_COLOR=never
    dr agysw
" >"$agysw_noarg_dr_out" 2>"$agysw_noarg_dr_err"
assert_eq "" "$(cat "$agysw_noarg_dr_out")" "dr agysw (no args) produces no stdout"
assert_eq "" "$(cat "$ai_log")" "dr agysw (no args) does not invoke agy"
assert_eq $'agylo\n  agy logout\nagyli\n  agy login\nagyst\n  agy login --status' "$(cat "$agysw_noarg_dr_err")" "dr agysw (no args) prints clean nested trace"

agysw_noarg_live_out="$(
    PATH="${ai_bin}:${PATH}" bash -c "
        source '${REPO_DIR}/init.sh'
        LAZY_COLOR=never
        agysw
    " 2>/dev/null
)"
assert_eq $'MOCK_AGY_OUT:logout\nMOCK_AGY_OUT:login\nMOCK_AGY_OUT:login --status' "$agysw_noarg_live_out" "live agysw (no args) stdout stays clean"
assert_eq $'agy [logout]\nagy [login]\nagy [login] [--status]' "$(cat "$ai_log")" "live agysw (no args) forwards no stray empty arguments"

# 20c. Test agysw short-circuits / propagates failure on logout, login, or status
: > "$ai_log"
agysw_fail_logout_rc=0
PATH="${ai_bin}:${PATH}" MOCK_AGY_FAIL_ON=logout bash -c "
    source '${REPO_DIR}/init.sh'
    LAZY_COLOR=never
    agysw
" >/dev/null 2>&1 || agysw_fail_logout_rc=$?
assert_eq "1" "$agysw_fail_logout_rc" "agysw returns non-zero when logout fails"
assert_eq "agy [logout]" "$(cat "$ai_log")" "agysw stops before login when logout fails"

: > "$ai_log"
agysw_fail_login_rc=0
PATH="${ai_bin}:${PATH}" MOCK_AGY_FAIL_ON=login bash -c "
    source '${REPO_DIR}/init.sh'
    LAZY_COLOR=never
    agysw --no-browser
" >/dev/null 2>&1 || agysw_fail_login_rc=$?
assert_eq "1" "$agysw_fail_login_rc" "agysw returns non-zero when login fails"
assert_eq $'agy [logout]\nagy [login] [--no-browser]' "$(cat "$ai_log")" "agysw stops before status check when login fails"

: > "$ai_log"
agysw_fail_status_rc=0
PATH="${ai_bin}:${PATH}" MOCK_AGY_FAIL_ON=status bash -c "
    source '${REPO_DIR}/init.sh'
    LAZY_COLOR=never
    agysw
" >/dev/null 2>&1 || agysw_fail_status_rc=$?
assert_eq "1" "$agysw_fail_status_rc" "agysw returns non-zero when final status check fails"
assert_eq $'agy [logout]\nagy [login]\nagy [login] [--status]' "$(cat "$ai_log")" "agysw runs logout, login, and status before propagating status failure"

ai_help_out="$(
    bash -c "
        source '${REPO_DIR}/init.sh'
        LAZY_COLOR=never
        lazy-help cld
        lazy-help cldd
        lazy-help agyd
        lazy-help agyli
        lazy-help agylo
        lazy-help agyst
        lazy-help agyuse
        lazy-help agysw
    "
)"
assert_contains "$ai_help_out" "╭─ cld  (ai commands)" "lazy-help cld shows ai commands category"
assert_contains "$ai_help_out" "Expands to: claude" "lazy-help cld shows expansion"
assert_contains "$ai_help_out" "╭─ cldd  (ai commands)" "lazy-help cldd shows ai commands category"
assert_contains "$ai_help_out" "Expands to: claude --dangerously-skip-permissions" "lazy-help cldd shows expansion"
assert_contains "$ai_help_out" "╭─ agyd  (ai commands)" "lazy-help agyd shows ai commands category"
assert_contains "$ai_help_out" "Expands to: agy --dangerously-skip-permissions" "lazy-help agyd shows expansion"
assert_contains "$ai_help_out" "╭─ agyli  (ai commands)" "lazy-help agyli shows ai commands category"
assert_contains "$ai_help_out" "Expands to: agy login" "lazy-help agyli shows expansion"
assert_contains "$ai_help_out" "Sign in to an Antigravity CLI account." "lazy-help agyli shows docs"
assert_contains "$ai_help_out" "╭─ agylo  (ai commands)" "lazy-help agylo shows ai commands category"
assert_contains "$ai_help_out" "Expands to: agy logout" "lazy-help agylo shows expansion"
assert_contains "$ai_help_out" "Sign out of the current Antigravity CLI account and clear saved credentials." "lazy-help agylo shows docs"
assert_contains "$ai_help_out" "╭─ agyst  (ai commands)" "lazy-help agyst shows ai commands category"
assert_contains "$ai_help_out" "Expands to: agy login --status" "lazy-help agyst shows expansion"
assert_contains "$ai_help_out" "Show the currently signed-in Antigravity CLI account." "lazy-help agyst shows docs"
assert_contains "$ai_help_out" "╭─ agyuse  (ai commands)" "lazy-help agyuse shows ai commands category"
assert_contains "$ai_help_out" "Expands to: agy usage" "lazy-help agyuse shows expansion"
assert_contains "$ai_help_out" "Show Antigravity CLI account quota usage." "lazy-help agyuse shows docs"
assert_contains "$ai_help_out" "╭─ agysw  (ai commands)" "lazy-help agysw shows ai commands category"
assert_contains "$ai_help_out" "Switch Antigravity CLI accounts (logout, login, then show active account)." "lazy-help agysw shows docs"

printf 'Tests finished: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
(( FAIL_COUNT == 0 ))
