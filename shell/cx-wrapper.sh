# cx-cli shell integration. This file is installed and may be safely replaced on update.
[ -f "$HOME/.cx-profiles/env.sh" ] && source "$HOME/.cx-profiles/env.sh"
if [ -n "${BASH_VERSION:-}" ] && [ -f "$HOME/.bash_completion.d/cx" ]; then
    source "$HOME/.bash_completion.d/cx"
fi

cx() {
    command cx "$@"
    local ret=$?
    [ -f "$HOME/.cx-profiles/env.sh" ] && source "$HOME/.cx-profiles/env.sh"
    [ -f "$HOME/.cx-profiles/shell-wrapper.sh" ] && source "$HOME/.cx-profiles/shell-wrapper.sh"
    return $ret
}

# Keep persisted history aligned with the provider selected on disk. The direct
# resume command defaults to all working directories; /resume still exposes its
# own Cwd/All picker inside the TUI.
codex() {
    local subcommand="${1:-}"
    case "$subcommand" in
        ""|resume|fork|archive|delete|unarchive)
            command cx sync-history --quiet || return $?
            ;;
    esac

    if [ "$subcommand" = "resume" ]; then
        local arg has_all=0
        for arg in "$@"; do
            [ "$arg" = "--all" ] && has_all=1
        done
        if [ "$has_all" -eq 0 ]; then
            shift
            command codex resume --all "$@"
            return $?
        fi
    fi
    command codex "$@"
}
