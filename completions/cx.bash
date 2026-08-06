# cx bash 补全
_cx_completions() {
    local cur prev cmds
    cur="${COMP_WORDS[COMP_CWORD]}"
    prev="${COMP_WORDS[COMP_CWORD-1]}"
    cmds="list current add use edit test exec rm rename show export import-file import backup doctor fix update help"

    if [ "$COMP_CWORD" -eq 1 ]; then
        COMPREPLY=($(compgen -W "$cmds" -- "$cur")); return
    fi

    case "$prev" in
        use|rm|show|test|edit|rename|exec)
            local names
            names=$(jq -r '.profiles | keys[]' "$HOME/.cx-profiles/profiles.json" 2>/dev/null)
            COMPREPLY=($(compgen -W "$names" -- "$cur")); return ;;
    esac

    case "${COMP_WORDS[1]}" in
        add|edit) COMPREPLY=($(compgen -W "--key --url --tag --wire" -- "$cur")) ;;
        list)     COMPREPLY=($(compgen -W "--tag" -- "$cur")) ;;
        export)   COMPREPLY=($(compgen -W "--file" -- "$cur")) ;;
    esac
}
complete -F _cx_completions cx
