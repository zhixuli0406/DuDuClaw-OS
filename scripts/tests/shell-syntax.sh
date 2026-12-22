#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../.."
git ls-files --cached --others --exclude-standard -z |
(
    posix=0
    bash_scripts=0
    while IFS= read -r -d '' path; do
        [[ -f "$path" ]] || continue
        # Include shell scripts without extensions, such as initramfs hooks.
        case "${path##*/}" in
            *.sh) ;;
            *.*) continue ;;
        esac
        IFS= read -r first_line < "$path" || true
        case "$first_line" in
            '#!/bin/sh'|'#!/usr/bin/env sh')
                sh -n -- "$path"
                posix=$((posix + 1))
                ;;
            '#!/bin/bash'|'#!/usr/bin/env bash')
                bash -n -- "$path"
                bash_scripts=$((bash_scripts + 1))
                ;;
            '#!'*) ;;
            *)
                # Sourced shell files have no interpreter declaration.
                if [[ "$path" == *.sh ]]; then
                    bash -n -- "$path"
                    bash_scripts=$((bash_scripts + 1))
                fi
                ;;
        esac
    done
    printf 'shell-syntax: sh -n passed for %s files, bash -n passed for %s files\n' "$posix" "$bash_scripts"
)
