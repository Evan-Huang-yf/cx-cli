# cx bash 补全
_cx_completions() {
    local cur prev cmds
    cur="${COMP_WORDS[COMP_CWORD]}"
    prev="${COMP_WORDS[COMP_CWORD-1]}"
    cmds="list current add use edit test run exec ps rm rename show export import-file import backup doctor fix sync-history update help"

    if [ "$COMP_CWORD" -eq 1 ]; then
        COMPREPLY=($(compgen -W "$cmds" -- "$cur")); return
    fi

    case "$prev" in
        use|rm|show|test|edit|rename|run|exec)
            local names
            names=$(jq -r '.profiles | keys[]' "$HOME/.cx-profiles/profiles.json" 2>/dev/null)
            COMPREPLY=($(compgen -W "$names" -- "$cur")); return ;;
    esac

    case "${COMP_WORDS[1]}" in
        add|edit) COMPREPLY=($(compgen -W "--key --url --tag --wire" -- "$cur")) ;;
        list)     COMPREPLY=($(compgen -W "--tag" -- "$cur")) ;;
        export)   COMPREPLY=($(compgen -W "--file" -- "$cur")) ;;
        run)      COMPREPLY=($(compgen -W "--resume --" -- "$cur")) ;;
        use)      COMPREPLY=($(compgen -W "--no-restart" -- "$cur")) ;;
        sync-history) COMPREPLY=($(compgen -W "--quiet" -- "$cur")) ;;
    esac
}
complete -F _cx_completions cx
