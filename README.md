# lazy-bashrc

**lazy-bashrc** ([github.com/D8ug/lazy-bashrc](https://github.com/D8ug/lazy-bashrc)) is a modular, composable Bash `.bashrc` alias and function framework with blue execution tracing, dry-run (`dr`) support, interactive `fzf` command browsing (`lazy-help`), and per-project `.bashrc` symlinks.

## Features

- **Composable aliases & functions**: Aliases created with `lazy_alias` are backed by Bash functions, so functions can call aliases and other functions seamlessly while preserving `cd` and environment changes in the current shell.
- **Blue command tracing (`stderr`)**: Every command and registered function call prints to `stderr` in blue before running, with indentation for nested calls.
- **Dry-run mode (`dr <command>`)**: Prints the full nested command trace without executing underlying system or builtin commands.
- **Environment config (`config.env`)**: Keeps machine-specific paths and display settings (such as `LAZY_WORK_DIR` and `LAZY_MAIN_BRANCH`) out of version control.
- **User + Root (`sudo su`) support**: `install.sh` hooks `init.sh` into both `~/.bashrc` and `/root/.bashrc`.

## Project Layout

```text
lazy-bashrc/
├── CLAUDE.md            # Repo guide, implementation conventions, and PR rules
├── init.sh              # Entry point sourced by ~/.bashrc and /root/.bashrc
├── install.sh           # Adds/removes bashrc hooks and creates config.env
├── refresh.sh           # Runs cb -> gcom -> gpl and reloads ~/.bashrc (when sourced)
├── config.env.example   # Config template (copy to config.env)
├── lib/
│   └── core.sh          # lazy_alias, lazy_register, lazy_run, dr
├── aliases/
│   ├── ai.sh            # AI CLI shortcuts (cld, cldd, agyd, agyli, agylo, agyst, agyuse, agysw)
│   ├── apt.sh           # sai, saui -> sudo apt install/remove -y
│   ├── git.sh           # Git shortcuts & workflow functions (gco, gs, gam, gps*, etc.)
│   └── system.sh        # System shortcuts (sus -> sudo su)
├── functions/
│   ├── c_dev.sh         # compc, runc, srunc, compcd, runcd, vimc
│   ├── examples.sh      # Example composite functions (commented out)
│   ├── fzf.sh           # Enables fzf Ctrl+R history search in interactive shells
│   ├── help.sh          # lazy-help (aliases: lhelp, lhlp, mn) -> fuzzy command/category browser
│   ├── navigation.sh    # cd-work, cb, c.., b, mcdir, cd_and_ls, cnl, fuzzy_cd, fcd
│   ├── prompt.sh        # Custom PS1 prompt (user@host, cwd, git branch, exit status)
│   ├── refresh.sh       # refresh -> runs refresh.sh and sources ~/.bashrc
│   └── system.sh        # plz, am_root, fuzzy_cp, fcp, own, ownr
├── projects/
│   └── README.md        # Drop symlinks here (e.g. snake.bashrc -> external repo)
└── tests/
    └── test_lazy_bashrc.sh
```

## Quick Start

```bash
sudo mkdir -p /opt/git && sudo chown "$(id -u):$(id -g)" /opt/git
git clone https://github.com/D8ug/lazy-bashrc.git /opt/git/lazy-bashrc
cd /opt/git/lazy-bashrc
source ./install.sh
```

*(You can also clone into any user-writable directory such as `~/git/lazy-bashrc` and set `LAZY_WORK_DIR` in `config.env`.)*

Sourcing `install.sh` ensures `fzf` is installed, adds hooks in `~/.bashrc` and `/root/.bashrc`, creates `config.env`, and immediately runs `source ~/.bashrc` in your current shell.

To install only for the current user (skipping `/root/.bashrc`), run `source ./install.sh --user-only`. To uninstall, run `./install.sh --uninstall`.

To pull the latest `main` (`cb` → `gcom` → `gpl`) and reload commands in your current shell:

```bash
refresh
```

## Baseline Commands

| Command | Expands to |
| --- | --- |
| `sai <pkg...>` | `sudo apt install -y <pkg...>` |
| `saui <pkg...>` | `sudo apt remove -y <pkg...>` |
| `gs` | `git status` |
| `gb` / `g` | `git branch --show-current` (`g` aliases `gb`) |
| `gco <args...>` | `git checkout <args...>` |
| `gcom` | `gco "${LAZY_MAIN_BRANCH:-main}"` (`git checkout main` by default, or `master` etc. via `config.env`) |
| `gcod` | `gco develop` (`git checkout develop`) |
| `fgco [query]` | Fuzzy branch checkout using `fzf` |
| `gcob [branch]` | `gco -b <branch>` (prompts for branch name if omitted) |
| `gd [args...]` | `git diff [args...]` |
| `gds [args...]` | `gd --staged [args...]` (`git diff --staged [args...]`) |
| `gdm [args...]` | `gd "${LAZY_MAIN_BRANCH:-main}" [args...]` (`git diff main [args...]` by default, or `master` etc. via `config.env`) |
| `gdd [args...]` | `gd develop [args...]` (`git diff develop [args...]`) |
| `gl [args...]` | `git log --oneline --graph --decorate [args...]` |
| `gpl [args...]` | `git pull [args...]` |
| `gcl <repo> [args...]` | `git clone --recursive <repo> [args...]` |
| `gcm [message]` | `git commit -m "<message>"` (prompts for commit message if omitted) |
| `gcmm [args...]` | `git commit --amend [args...]` |
| `gcp <args...>` | `git cherry-pick <args...>` |
| `grbs <args...>` | `git rebase -i <args...>` |
| `grbsm [args...]` | `grbs "${LAZY_MAIN_BRANCH:-main}" [args...]` (`git rebase -i main [args...]` by default) |
| `grbsd [args...]` | `grbs develop [args...]` (`git rebase -i develop [args...]`) |
| `gh [args...]` | `git stash [args...]` |
| `ghp [args...]` | `gh pop [args...]` (`git stash pop [args...]`) |
| `gth [args...]` | `command gh [args...]` (GitHub CLI, bypassing the `gh` stash alias) |
| `gps [args...]` | `git push [args...] origin <current_branch>` |
| `gpsf [args...]` | `git push --force-with-lease [args...] origin <current_branch>` |
| `gpsfff [args...]` | `git push --force [args...] origin <current_branch>` |
| `gam` | Runs `gs` and `git add` on unstaged modified files only |
| `gacmmnp [args...]` | Runs `gam` → `gcmm [args...]` → `gpsf` |
| `gsmur [args...]` | `git submodule update --recursive [args...]` |
| `cd-work <dir>` | `cd "${LAZY_WORK_DIR}/<dir>"` |
| `cb` | `cd-work lazy-bashrc` (`cd /opt/git/lazy-bashrc`) |
| `c`, `cc`, `ccc`, ... | `cd ..`, `cd ../..`, `cd ../../..`, ... (up to 16 levels) |
| `b` | `cd -` (switch back to previous directory) |
| `mcdir <dir>` | `mkdir -p <dir>` and `cd <dir>` |
| `cd_and_ls [dir]` / `cnl [dir]` | `cd` into `[dir]` and run `ls` |
| `fuzzy_cd [q]` / `fcd [q]` | Fuzzy-select a subdirectory with `fzf` and `cd` into it |
| `fuzzy_cp [q]` / `fcp [q]` | Fuzzy-select files with `fzf` and copy them into `./gocha/` |
| `plz` | Reruns the previous command with `sudo` |
| `am_root` | Returns `0` if `whoami` is `root` |
| `own <path...>` / `ownr <path...>` | `chown` (or recursive `chown -R`) path(s) to current user |
| `compc <files...>` | Compiles C files with `gcc -Werror -Wall -o ./mybin` and `chmod 755 ./mybin` |
| `compcd <files...>` | Same as `compc` without `-Werror -Wall` |
| `runc <files...>` | Runs `compc <files...>` then `./mybin` |
| `srunc <files...>` | Runs `compc <files...>` then `sudo ./mybin` |
| `runcd <files...>` | Runs `compcd <files...>` then `./mybin` |
| `vimc <name>` | Creates `<name>.c` with a C `main` skeleton (if missing) and opens `vim` |
| `refresh [rc]` | Runs `refresh.sh` and sources `~/.bashrc` (or `[rc]`) in current shell |
| `sus [args...]` | `sudo su [args...]` |
| `cld [args...]` | `claude [args...]` |
| `cldd [args...]` | `claude --dangerously-skip-permissions [args...]` |
| `agyd [args...]` | `agy --dangerously-skip-permissions [args...]` |
| `agyli [args...]` | `agy login [args...]` |
| `agylo [args...]` | `agy logout [args...]` |
| `agyst [args...]` | `agy login --status [args...]` |
| `agyuse [args...]` | `agy usage [args...]` |
| `agysw [args...]` | Runs `agylo` → `agyli [args...]` → `agyst` (switch Antigravity accounts) |
| `log_color <color> <msg>` | Prints `<msg>` to `stderr` using a named color (`red`, `green`, `yellow`, `blue`, `magenta`, `cyan`, `gray`) or ANSI code |
| `log_red` / `log_blue` / ... | Shorthand wrappers (`log_red`, `log_green`, `log_yellow`, `log_blue`, `log_magenta`, `log_cyan`, `log_gray`) |
| `validate [question]` | Prompts `are you sure? <question>? [y/n]` on `stderr`; returns 0 on `y`/`yes` |
| `lazy_prompt <label> [args...]` | Uses `[args...]` or shows a styled `╭─ <label>` / `╰─› ` prompt on `stderr` and stores trimmed input in `_LAZY_PROMPT_VAL` |
| `lazy_doc <cmd> <doc...>` | Attaches or overrides documentation text shown by `lazy-help` for `<cmd>` |
| `lazy-help [cmd \| category]` / `lhelp` / `lhlp` / `mn` | Interactive `fzf` browser across command categories (including `projects/*`), with Backspace-to-go-back and direct `<cmd>` lookup |
| `Ctrl+R` | Fuzzy-search shell command history using `fzf` |
| `PS1` prompt | Displays `user@host`, `cwd`, `(git-branch*)`, and non-zero exit codes |
| `dr <cmd> [args...]` | Dry-run: prints what `<cmd>` will run without executing |

## Adding Aliases and Composite Functions

Add new aliases in `aliases/*.sh`:

```bash
lazy_alias gcob gco -b
```

Add composite functions in `functions/*.sh` using `lazy_run` and `lazy_register`:

```bash
cd-work() {
    lazy_run cd "${LAZY_WORK_DIR}/${1:-}"
}
lazy_register cd-work

cb() {
    lazy_run cd-work lazy-bashrc
}
lazy_register cb
```

Running `cb` or `dr cb` prints:

```text
cd-work lazy-bashrc
  cd /opt/git/lazy-bashrc
```

## Per-Project Bashrc Symlinks

Each of your repositories can maintain its own `*.bashrc` file outside `lazy-bashrc` and compose on top of `lazy-bashrc` functions:

```bash
# Inside /opt/git/snake/snake.bashrc:
lazy_alias ms make snake-game

snake-ship() {
    lazy_run gco main
    lazy_run ms
}
lazy_register snake-ship
```

Symlink it into `projects/` (gitignored) or set `LAZY_PROJECTS_DIR` in `config.env`:

```bash
ln -s /opt/git/snake/snake.bashrc /opt/git/lazy-bashrc/projects/snake.bashrc
```

## Running Tests

```bash
bash tests/test_lazy_bashrc.sh
```
