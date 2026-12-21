# AI CLI shortcuts

lazy_alias cld claude
lazy_alias cldd claude --dangerously-skip-permissions
lazy_alias agyd agy --dangerously-skip-permissions
lazy_alias agyli agy login
lazy_alias agylo agy logout
lazy_alias agyst agy login --status
lazy_alias agyuse agy usage

# Switch Antigravity CLI accounts (logout, login, then show active account).
unalias agysw 2>/dev/null || true
agysw() {
    lazy_run agylo && lazy_run agyli "$@" && lazy_run agyst
}
lazy_register agysw

lazy_doc cld "Run Claude Code CLI."
lazy_doc cldd "Run Claude Code CLI with --dangerously-skip-permissions."
lazy_doc agyd "Run Antigravity CLI with --dangerously-skip-permissions."
lazy_doc agyli "Sign in to an Antigravity CLI account."
lazy_doc agylo "Sign out of the current Antigravity CLI account and clear saved credentials."
lazy_doc agyst "Show the currently signed-in Antigravity CLI account."
lazy_doc agyuse "Show Antigravity CLI account quota usage."
lazy_doc agysw "Switch Antigravity CLI accounts (logout, login, then show active account)."
