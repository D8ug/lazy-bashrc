# CLAUDE.md

Guidance for Claude Code, Antigravity, and other AI coding agents working in `lazy-bashrc`.

## What This Repo Is Made For

`lazy-bashrc` is a modular, composable Bash alias and function framework for daily interactive terminal workflows across both regular user shells (`~/.bashrc`) and root sessions (`/root/.bashrc`, `sudo su`, `plz`).

Unlike plain Bash `alias` definitions—which don't compose cleanly inside functions and are invisible when debugging—`lazy-bashrc` provides:

- **Function-backed composable aliases (`lazy_alias`)**: Every alias is defined as a registered Bash function running in the current shell, so functions can call aliases and other functions while preserving directory changes (`cd`) and shell state.
- **Indented blue command tracing on `stderr` (`lazy_run`)**: Every command prints to `stderr` in blue before running, indented by call depth (`_LAZY_DEPTH`), keeping `stdout` clean for pipes and command substitution.
- **Safe dry-run execution (`dr <cmd> [args...]`)**: Steps through registered `lazy-bashrc` functions to print the full nested command trace to `stderr` without executing leaf system or builtin commands.
- **Interactive fuzzy help (`lazy-help` / `lhelp` / `lhlp` / `mn`)**: Automatically indexes commands, categories, expansions, source files, and documentation (`lazy_doc` or preceding `#` comments) into an `fzf` browser and direct lookup CLI.
- **Local & per-project extensibility**: Machine-specific settings live in gitignored `config.env`, personal overrides in gitignored `local/*.sh`, and external repo commands via symlinks in gitignored `projects/` (`*.bashrc`, `*.sh`, `*.bash`).

---

## Mandatory PR & Subagent Review Rules

> **IMPORTANT**: Every new command, feature, fix, or documentation update in this repository **must** go through a dedicated branch, a GitHub Pull Request, and an independent subagent review loop before merging to `main`. Never push directly to `main`, and never merge a PR without a zero-comment approval from a separate subagent.

Follow these exact steps for every change:

1. **Create a new branch from latest `main`**
   - Sync `main` first: `git checkout main && git pull --ff-only`
   - Create a focused branch: `git checkout -b <type>/<short-description>` (e.g., `feat/docker-aliases`, `fix/prompt-exit-code`, `docs/update-guide`).
2. **Implement, document, and run the test suite**
   - Follow all implementation conventions below (including `+x` permissions on `.sh` files, `lazy_doc` / `#` docs, `README.md` updates, and tests in `tests/test_lazy_bashrc.sh`).
   - Run `bash tests/test_lazy_bashrc.sh` and verify **0 failures**.
3. **Push the branch and open a new GitHub PR**
   - Push to `origin`: `git push -u origin <branch>`
   - Open a PR targeting `main`: `command gh pr create --base main --title "..." --body "..."`
4. **Have a different agent (a subagent) review the PR**
   - Spawn an independent **subagent** to review the PR diff (`command gh pr diff <PR#>`) and the touched files.
   - Instruct the reviewer subagent to inspect correctness, dry-run (`dr`) side-effect safety, interactive shell hygiene (no leaked options/vars, clean `stdout`), file permissions (`100755` on `.sh` files), `lazy-help` / `README.md` documentation accuracy, and test coverage.
   - The authoring agent must **not** self-approve.
5. **Enforce the zero-comment approval gate (fix & re-review loop)**
   - You may merge the PR to `main` **only** once a reviewing subagent **approves the PR with zero comments** (no bugs, edge cases, missing tests, doc discrepancies, or nitpicks).
   - If the reviewing subagent leaves **any** comments or requested changes:
     1. Fix every issue on the branch.
     2. Re-run `bash tests/test_lazy_bashrc.sh` until all tests pass.
     3. Commit and push the fixes to update the PR.
     4. Run the subagent review again on the updated PR (spawn a fresh review / re-verify) and repeat until a subagent approves with **no comments at all**.
6. **Merge to `main` and sync locally**
   - Merge the approved PR: `command gh pr merge <PR#> --merge`
   - Return to an updated `main`: `git checkout main && git pull --ff-only`

---

## Architecture & Load Order

```text
lazy-bashrc/
├── CLAUDE.md            # Repo overview, implementation rules, and PR/subagent workflow
├── README.md            # User-facing documentation and baseline command reference
├── init.sh              # Entry point sourced by ~/.bashrc and /root/.bashrc
├── install.sh           # Installs/uninstalls bashrc hooks, ensures fzf, chmod +x, config.env
├── refresh.sh           # Runs cb -> gcom -> gpl and reloads ~/.bashrc when sourced
├── config.env.example   # Tracked default configuration template
├── config.env           # Gitignored local machine overrides
├── lib/
│   └── core.sh          # Core runtime: lazy_alias, lazy_register, lazy_run, dr, lazy_doc, prompts, colors
├── aliases/             # Categorized lazy_alias definitions & domain helpers (ai, apt, git, system)
├── functions/           # Composite functions, prompt, fzf bindings, lazy-help, navigation, C helpers
├── projects/            # Gitignored symlinks to external repo *.bashrc / *.sh / *.bash files
├── local/               # Optional gitignored local *.sh overrides
└── tests/
    └── test_lazy_bashrc.sh  # Self-contained Bash test suite (mocks, isolated git repos, PTY tests)
```

### How `init.sh` Loads Everything

When `init.sh` is sourced:
1. Resolves `LAZY_BASHRC_DIR` (following symlinks) and exports it.
2. Sources configuration in ascending precedence:
   - `${LAZY_BASHRC_DIR}/config.env.example`
   - `${LAZY_BASHRC_DIR}/config.env` (or `${LAZY_BASHRC_DIR}/.env` if `config.env` is absent)
   - `${XDG_CONFIG_HOME:-$HOME/.config}/lazy-bashrc/config.env`
   - Exports `LAZY_MAIN_BRANCH` (defaults to `main`).
3. Sources `lib/core.sh`, which resets `_LAZY_FUNCTIONS`, `_LAZY_CMD_CATEGORY`, `_LAZY_CMD_SOURCE`, `_LAZY_CMD_EXPANSION`, `_LAZY_CMD_DOC`, and `_LAZY_CATEGORIES` (so reloading `~/.bashrc` is idempotent) and registers core runtime helpers under `core commands`.
4. Sources command files via `_lazy_source_dir` in order:
   - `aliases/*.sh` → category `<name> commands` (e.g., `git commands`)
   - `functions/*.sh` → category `<name> commands` (except `functions/help.sh`, which registers `lazy-help` and its aliases under `core commands`)
   - `${LAZY_PROJECTS_DIR:-$LAZY_BASHRC_DIR/projects}/*.{bashrc,sh,bash}` → category `<filename> commands` (broken symlinks print a warning to `stderr` and are skipped)
   - `local/*.sh` → category `local commands`
5. Uses `shopt -s extdebug` while sourcing to attribute public functions (names not starting with `_`) to their source file and category, then restores prior `nullglob` and `extdebug` states and unsets internal loader functions.

---

## Core Runtime Primitives (`lib/core.sh`)

- **`lazy_alias <name> <command...>`**
  Validates `<name>`, runs `unalias <name>`, defines `<name>() { lazy_run <quoted_cmd> "$@"; }`, records `_LAZY_CMD_EXPANSION[<name>]`, and calls `lazy_register <name>`. Pass command tokens as separate arguments (`lazy_alias gco git checkout`)—preferred whenever an argument itself contains spaces—or as a single whitespace-delimited string (`lazy_alias sai "sudo apt install -y"`).
- **`lazy_run <command...>`**
  Prints the shell-formatted command in blue to `stderr` (indented by `_LAZY_DEPTH` × `LAZY_INDENT`).
  - If `$1` is registered in `_LAZY_FUNCTIONS`, increments `_LAZY_DEPTH` and calls `"$@"` **even during `LAZY_DRY_RUN=1`** so nested traces render completely.
  - If `$1` is an unregistered leaf command (external binary or shell builtin like `cd`), returns `0` without running when `LAZY_DRY_RUN=1`, or executes `"$@"` in live mode.
- **`lazy_register <fn...>`**
  Registers custom functions in `_LAZY_FUNCTIONS` and records source/category metadata so `lazy_run`, `dr`, and `lazy-help` recognize them.
- **`dr <command> [args...]`**
  Temporarily sets `LAZY_DRY_RUN=1` (and restores the previous `LAZY_DRY_RUN` value on return; returns `2` with a usage message on `stderr` if called with no arguments):
  - If `$1` is registered in `_LAZY_FUNCTIONS`, invokes `"$@"` so its internal `lazy_run` / `_lazy_print_cmd` calls print the full nested trace without executing leaf commands.
  - If `$1` is **not** registered in `_LAZY_FUNCTIONS` (an external binary, shell builtin, or unregistered function), prints the formatted command to `stderr` via `_lazy_print_cmd "$@"` and returns `0` without executing `"$@"`. (This is why `lazy_register` is required for `dr` to step inside custom functions.)
- **`lazy_doc <cmd> <description...>`**
  Attaches or overrides documentation text displayed by `lazy-help <cmd>`.
- **`lazy_prompt <label> [args...]`**
  Uses `[args...]` if supplied; otherwise renders a styled `╭─ <label>` / `╰─› ` prompt on `stderr`, trims leading/trailing whitespace, returns `1` on empty/whitespace-only input, and stores the result in `_LAZY_PROMPT_VAL`.
- **`validate [question]`**
  Prompts `are you sure? <question>? [y/n] ` on `stderr` and returns `0` only for `y`/`yes` (case-insensitive).
- **`log_color <color> <msg...>` / `log_{red,green,yellow,blue,magenta,cyan,gray} <msg...>`**
  Prints colored output to `stderr`, respecting `NO_COLOR` and `LAZY_COLOR` (`auto` | `always` | `never`).

---

## Implementation Conventions & Guardrails

1. **Never use raw `alias`**
   - Always use `lazy_alias` for aliases and `lazy_run` + `lazy_register` for composite functions.
   - If converting an old alias into a custom function, include `unalias <name> 2>/dev/null || true` above `name() { ... }` so Bash parses the function definition cleanly on reload.

2. **Preserve strict dry-run (`dr`) safety**
   - Running `dr <cmd>` must **never** mutate files, directories, permissions, git state, or shell working directory, and must produce **no command `stdout`**.
   - Any direct side effect not wrapped by `lazy_run` (such as `cat > "$file"`, redirections, or `chmod`) **must** check `[[ "${LAZY_DRY_RUN:-0}" == "1" ]]` and trace via `_lazy_print_cmd` (or skip) instead of mutating state (see `vimc` in `functions/c_dev.sh` and `refresh` in `functions/refresh.sh`).
   - Remember that `lazy_run <leaf_cmd>` is a no-op returning `0` with empty `stdout` under `dr`; perform read-only inspections directly (e.g., `git branch --show-current`) and pass the resulting arguments to `lazy_run`.

3. **Interactive shell hygiene**
   - Sourced files (`init.sh`, `lib/*.sh`, `aliases/*.sh`, `functions/*.sh`, and `install.sh` / `refresh.sh` when sourced) execute directly inside the user's interactive shell:
     - **Never** enable `set -e`, `set -u`, or `set -o pipefail` in sourced execution paths (in dual-mode scripts like `install.sh` and `refresh.sh`, gate `set -euo pipefail` behind `if [[ "${BASH_SOURCE[0]}" == "$0" ]]`).
     - Declare all function variables `local`. `unset` any top-level temporary variables or helper functions at the bottom of sourced files.
     - Prefix internal helper functions with `_` (e.g., `_lazy_gps`, `_lazy_own`) so `init.sh` does not expose them as public commands in `lazy-help`.
     - Restore any `shopt` flags (`nullglob`, `extdebug`, etc.) you toggle.
     - Keep `stdout` strictly for data output; write prompts, traces, warnings, and usage errors (`return 2` for invalid arguments) to `stderr` (`>&2`).

4. **Document every command for `lazy-help` and `README.md`**
   - `lazy-help` extracts contiguous `# ...` comment lines immediately preceding a function or `lazy_alias` (any blank line or intervening statement such as `unalias` resets the comment buffer), or reads `_LAZY_CMD_DOC` set via `lazy_doc`.
   - Use `lazy_doc <cmd> "..."` whenever an intervening statement precedes a function, or when multiple commands/aliases are defined together or in loops.
   - Update `README.md` (the **Project Layout** tree when adding files, and the **Baseline Commands** table when adding or changing commands).

5. **Keep all tracked `.sh` files executable (`100755`)**
   - Every tracked `*.sh` file in the repo **must** have executable permissions (`chmod +x <file>.sh`). `tests/test_lazy_bashrc.sh` enforces that `git ls-files -s -- '*.sh'` reports mode `100755` for every `.sh` file.

6. **Testing requirements (`tests/test_lazy_bashrc.sh`)**
   - Run the full suite with:
     ```bash
     bash tests/test_lazy_bashrc.sh
     ```
   - When adding a new `.sh` file, add it to the `bash -n` syntax check at the top of `tests/test_lazy_bashrc.sh`.
   - Add tests for every new command/feature covering:
     - `dr <cmd>` stderr trace, clean stdout, and zero side effects
     - Live execution using isolated temp directories, temp git repos, or mock binaries under `$TMP_DIR` (set `LAZY_COLOR=never` when asserting plain trace output)
     - Error handling / edge cases (missing arguments, blank prompt input, missing `fzf`, etc.)
     - `lazy-help <cmd>` output (category, expansion, and docs)

---

## Common `lazy_run` / `dr` / `lazy_alias` Traps (`WRONG` vs `RIGHT`)

Pay strict attention to these Bash and `lazy-bashrc` execution traps:

### 1. Inline `VAR=value` environment assignments in `lazy_run` / `lazy_alias`
`lazy_run` executes `"$@"` directly after parameter expansion, so Bash treats a leading `FOO=bar` token as a literal command name rather than an environment assignment.

```bash
# WRONG — fails at runtime with "CGO_ENABLED=0: command not found"
lazy_run CGO_ENABLED=0 go build ./...
lazy_alias gobuild CGO_ENABLED=0 go build ./...

# RIGHT (for external binaries like go, pytest, make) — wrap with `env`
lazy_run env CGO_ENABLED=0 go build ./...
lazy_alias gobuild env CGO_ENABLED=0 go build ./...
```

> **Note**: `lazy_run env VAR=value <cmd>` only works when `<cmd>` is an external executable on `$PATH`—`/usr/bin/env` cannot invoke Bash functions or `lazy_alias` commands (e.g., `gcom`). To temporarily override a variable for a `lazy-bashrc` function, save and restore the variable inside a registered wrapper function around `lazy_run <fn>`.

### 2. Chaining `&&` / `||` / `;` without wrapping every step in `lazy_run`
Under `dr`, `lazy_run <leaf_cmd>` prints its trace and returns `0`. Inside a registered function, any unwrapped command after `&&` or `;` will **execute for real during a dry-run**.

```bash
# WRONG — `./mybin` executes LIVE when the user runs `dr build_and_run`!
build_and_run() {
    lazy_run make build && ./mybin
}
lazy_register build_and_run

# RIGHT — wrap every command in `lazy_run`
build_and_run() {
    lazy_run make build && lazy_run ./mybin
}
lazy_register build_and_run
```

### 3. Assuming `lazy_run cd <dir>` (or a `cd` alias) changes `$PWD` during `dr`
Because `cd` is an unregistered shell builtin, `lazy_run cd "$repo_dir"`—as well as registered `cd` wrappers like `cb`, `cd-work`, or a project `cma` alias—leaves `$PWD` unchanged when `LAZY_DRY_RUN=1`.
- Any subsequent read-only command in the same function still runs in the caller's original `$PWD`.
- Built-in `lazy-bashrc` helpers that inspect `$PWD` directly—such as `gps`, `gpsf`, `gpsfff` (`git branch --show-current`), `gam`, `gacmmnp` (`git status --porcelain`), and `fgco` (`git branch -a`)—will inspect the **caller's** `$PWD` (or fail outside a git repo) if chained as `lazy_run cma && lazy_run gps` under `dr`.

```bash
# WRONG — under `dr`, `git branch --show-current` inspects the caller's old $PWD!
proj-push() {
    lazy_run cd "$PROJ_DIR" || return 1
    local branch
    branch="$(git branch --show-current)" || return 1
    lazy_run git push origin "$branch"
}
lazy_register proj-push

# RIGHT — pass explicit paths (`git -C`, full file paths) for read-only lookups
proj-push() {
    local branch
    branch="$(git -C "$PROJ_DIR" branch --show-current 2>/dev/null)" && [[ -n "$branch" ]] || return 1
    lazy_run cd "$PROJ_DIR" && lazy_run git push origin "$branch"
}
lazy_register proj-push
```

### 4. Shell operators (`|`, `&&`, `;`, `>`, `<`) inside `lazy_alias` or `lazy_run`
`lazy_alias` quotes tokens as literal arguments to `lazy_run`, and shell redirections like `>` on a `lazy_run` line are evaluated by Bash **before** `lazy_run` checks `LAZY_DRY_RUN` (truncating files during `dr`!). Likewise, piping `lazy_run cmd1 | grep ...` fails with exit status `1` under `dr` because `lazy_run` emits empty `stdout` during a dry-run.

```bash
# WRONG — passes "|" and "grep" as literal arguments to `docker`
lazy_alias errlogs "docker compose logs | grep ERROR"

# WRONG — truncates/creates `out.txt` even during `dr write_out`!
write_out() {
    lazy_run echo "hello" > out.txt
}
lazy_register write_out

# RIGHT (pipeline) — skip the downstream pipe under `dr` so `grep` does not fail on empty stdout
errlogs() {
    if [[ "${LAZY_DRY_RUN:-0}" == "1" ]]; then
        lazy_run docker compose logs "$@"
        return 0
    fi
    lazy_run docker compose logs "$@" | grep ERROR
}
lazy_register errlogs

# RIGHT (redirection) — trace in both modes and skip file mutation under `dr`
write_out() {
    _lazy_print_cmd write out.txt
    [[ "${LAZY_DRY_RUN:-0}" == "1" ]] && return 0
    printf 'hello\n' > out.txt
}
lazy_register write_out
```

### 5. Capturing `stdout` from `lazy_run` (`var="$(lazy_run ...)"`)
Under `dr`, leaf commands inside `lazy_run` do not run and emit empty `stdout`.

```bash
# WRONG — `sha` is empty during `dr`, producing a broken `git cherry-pick ''` trace
pick_head() {
    local sha
    sha="$(lazy_run git rev-parse HEAD)"
    lazy_run gcp "$sha"
}
lazy_register pick_head

# RIGHT — run read-only queries directly; use `lazy_run` for workflow actions
pick_head() {
    local sha
    sha="$(git rev-parse HEAD)" || return 1
    lazy_run gcp "$sha"
}
lazy_register pick_head
```

### 6. Forgetting `lazy_register` on custom functions
Without `lazy_register <fn>`, `dr <fn>` treats `<fn>` as an unregistered command—printing only `<fn>` and never stepping inside to trace its internal `lazy_run` calls. Always put `lazy_register <fn>` right after the function definition.

---

## Authoring External Per-Repo `<repo>.bashrc` Files

Other repositories can define their own repo-specific commands in an external `<repo>.bashrc` (or `*.sh` / `*.bash`) file stored in that repository and symlinked into `${LAZY_PROJECTS_DIR:-${LAZY_BASHRC_DIR}/projects}/`:

```bash
ln -s /opt/git/myapp/myapp.bashrc /opt/git/lazy-bashrc/projects/myapp.bashrc
```

### How External Project Files Integrate
- **Load order**: `init.sh` sources `projects/*.{bashrc,sh,bash}` (in extension order `bashrc`, `sh`, `bash`, and alphabetically within each extension) **after** `aliases/*.sh` and `functions/*.sh`, and **before** `local/*.sh`. External files can compose on top of built-in `lazy-bashrc` commands (`gco`, `gcom`, `gpl`, `cd-work`, `lazy_prompt`, `validate`, `log_green`, etc.). Note Trap #3 above: avoid chaining a repo `cd` alias (`cma`) with `$PWD`-inspecting built-ins (`gps`, `gpsf`, `gpsfff`, `gam`, `gacmmnp`, `fgco`) in "run-from-anywhere" functions; query `git -C "$MYAPP_DIR"` explicitly instead.
- **`lazy-help` category**: Every public command in `myapp.bashrc` is automatically indexed under the category **`myapp.bashrc commands`** (for `projects/`, the category includes the filename extension).

### Critical Rules for External `<repo>.bashrc` Files

1. **Resolve symlinks before computing the external repo's path (`BASH_SOURCE[0]` trap)**
   When `init.sh` sources `/opt/git/lazy-bashrc/projects/myapp.bashrc`, `${BASH_SOURCE[0]}` is the **symlink path inside `lazy-bashrc/projects/`**, *not* `/opt/git/myapp/myapp.bashrc`.
   ```bash
   # WRONG — resolves to /opt/git/lazy-bashrc/projects when loaded via symlink!
   MYAPP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

   # RIGHT — follow the symlink target with `readlink -f` first
   MYAPP_DIR="$(cd -P "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
   ```

2. **Namespace all public commands, variables, and private helpers**
   All files in `projects/` load globally into the same interactive shell session. Generic command names (`build`, `test`, `run`, `deploy`, `clean`) will silently overwrite commands from other symlinked repos or shadow shell builtins/binaries (e.g., `test` shadows Bash's `test` builtin!).
   - Prefix public commands with a short repo prefix: `myapp-build`, `myapp-test`, `cd-myapp` (or `cma`).
   - Prefix private helpers with `_<repo>_`: `_myapp_compose` (leading `_` keeps them hidden from `lazy-help`).
   - Prefix persistent repo directory variables (`MYAPP_DIR`) and `unset` any temporary top-level variables at the end of the file.

3. **Guard against standalone sourcing before `lazy-bashrc`**
   Include a top-of-file check so sourcing `<repo>.bashrc` directly without `lazy-bashrc` loaded fails cleanly without shell errors or `exit`ing the user's terminal.

### Canonical `<repo>.bashrc` Template

```bash
#!/usr/bin/env bash
# Per-project lazy-bashrc commands for myapp.
# Install: ln -s /opt/git/myapp/myapp.bashrc /opt/git/lazy-bashrc/projects/myapp.bashrc

if ! declare -F lazy_alias >/dev/null 2>&1; then
    printf 'myapp.bashrc: lazy-bashrc is not loaded (source /opt/git/lazy-bashrc/init.sh first)\n' >&2
    return 1 2>/dev/null || exit 1
fi

MYAPP_DIR="$(cd -P "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"

# Jump to the myapp repository root.
lazy_alias cma cd "$MYAPP_DIR"

# Run the myapp test suite from anywhere.
myapp-test() {
    lazy_run env PYTHONDONTWRITEBYTECODE=1 pytest "${MYAPP_DIR}/tests" "$@"
}
lazy_register myapp-test

# Pull latest main in myapp and run tests.
myapp-sync() {
    lazy_run cma && lazy_run gcom && lazy_run gpl && lazy_run myapp-test "$@"
}
lazy_register myapp-sync
```

### Headless Verification Recipe for External `<repo>.bashrc` Files

When developing `<repo>.bashrc` inside another repository, test it against `lazy-bashrc` in an isolated subshell (without modifying `~/.bashrc` or `/opt/git/lazy-bashrc/projects/`) using a temporary `XDG_CONFIG_HOME` override:

```bash
bash -euo pipefail -c '
    LAZY_DIR="/opt/git/lazy-bashrc"
    TARGET_RC="$(readlink -f "./myapp.bashrc")"

    bash -n "$TARGET_RC"

    tmp="$(mktemp -d)"
    trap '\''rm -rf "$tmp"'\'' EXIT
    mkdir -p "$tmp/projects" "$tmp/xdg/lazy-bashrc"
    ln -s "$TARGET_RC" "$tmp/projects/$(basename "$TARGET_RC")"
    printf "LAZY_PROJECTS_DIR=%q\nLAZY_COLOR=never\n" "$tmp/projects" > "$tmp/xdg/lazy-bashrc/config.env"

    XDG_CONFIG_HOME="$tmp/xdg" bash -c '\''
        source "$1/init.sh" &&
        [[ $- != *e* && $- != *u* && ! -o pipefail ]] &&
        [[ -n "${_LAZY_FUNCTIONS[myapp-sync]:-}" ]] &&
        dr myapp-sync &&
        lazy-help myapp-sync
    '\'' _ "$LAZY_DIR"
'
```

---

## Pre-PR Checklist

- [ ] Working on a dedicated branch off up-to-date `main` (never directly on `main`)
- [ ] All aliases use `lazy_alias`; all composite functions use `lazy_run` + `lazy_register`
- [ ] `dr <cmd>` produces the expected indented trace on `stderr`, zero `stdout`, and zero filesystem/git/PWD mutations
- [ ] No `set -e` / `set -u` / `set -o pipefail`, leaked `shopt` flags, or un-`local`ized variables in sourced files; private helpers start with `_`
- [ ] All tracked `*.sh` files have executable permissions (`chmod +x`, git mode `100755`)
- [ ] `lazy-help <cmd>` displays accurate docs (`#` comment directly above definition or `lazy_doc`) and `README.md` is updated
- [ ] New tests (`dr`, live execution, error/edge cases, `lazy-help`) added in `tests/test_lazy_bashrc.sh` (plus any new `.sh` file added to its `bash -n` list), and `bash tests/test_lazy_bashrc.sh` passes with `0 failed`
- [ ] GitHub PR opened and approved by an independent **subagent** with **zero comments** before merging to `main`

---

## GitHub CLI (`gh`) Tips in This Repo

- **Name collision with `gh` (`git stash`)**: Inside shells where `lazy-bashrc` is loaded, `gh` is a `lazy_alias` for `git stash`. Always run `command gh ...` (or the `gth` alias) when calling the GitHub CLI.
- **`gh pr view` GraphQL quirk on older `gh` versions**: On `gh` 2.46.x, plain `gh pr view <num>` can fail with a GraphQL deprecation error on classic `projectCards`. Query explicit JSON fields instead:
  ```bash
  command gh pr view <PR#> --json number,title,body,state,url,reviews,comments
  command gh pr diff <PR#>
  ```
