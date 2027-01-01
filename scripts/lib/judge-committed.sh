#!/bin/bash
copy_tree() {
    mkdir -p "$1/docs"
    cp -R scripts "$1/scripts" && cp -R docs/design "$1/docs/design" && cp -R .github "$1/.github" &&
        mkdir -p "$1/Ovation/App" && cp Ovation/App/OvationWindow.swift "$1/Ovation/App/"
}

damage() {
    local file="$1/docs/design/$2"
    sed "$3" "$file" > "$file.damaged" && mv "$file.damaged" "$file"
    grep -c -- "$4" "$file"
}

judged() {
    local out="$1/$2.out" status named
    env -u OVATION_DESIGN_ROOT bash "$1/scripts/$2" > "$out" 2>&1
    status=$?
    named="$(grep -c '^FAIL: .*committed' "$out")"
    printf '%s:%s' "$status" "$([ "${named:-0}" -ge 1 ] && echo yes || echo no)"
}
