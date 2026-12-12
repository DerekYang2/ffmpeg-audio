#!/usr/bin/env bash
# Lists and checks the DLLs each built ffmpeg.exe imports. A static build must only need Windows' own DLLs.
set -euo pipefail
shopt -s nullglob
exes=(/work/dist/*-win-*/ffmpeg.exe)
if [ ${#exes[@]} -eq 0 ]; then
    echo "No Windows ffmpeg.exe binaries found under /work/dist." >&2
    exit 1
fi
allowed='^(api-ms-win-crt-.*\.dll|kernel32\.dll|shell32\.dll|bcrypt\.dll|ucrtbase\.dll|msvcrt\.dll|advapi32\.dll|user32\.dll)$'
bad=0
for exe in "${exes[@]}"; do
    echo "$exe:"
    dlls=$(llvm-readobj --coff-imports "$exe" | sed -n 's/^ *Name: \(.*\.dll\)$/\1/Ip' | sort -fu)
    printf '%s\n' "$dlls" | tr '\n' ' '
    echo
    unexpected=$(printf '%s\n' "$dlls" | grep -viE "$allowed" || true)
    if [ -n "$unexpected" ]; then
        echo "Unexpected non-system DLL imports in $exe:" >&2
        printf '  %s\n' "$unexpected" >&2
        bad=1
    fi
done
exit "$bad"
