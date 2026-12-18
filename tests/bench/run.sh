#!/usr/bin/env bash
# What editing costs in this config, measured: startup, every key from
# reaching Neovim to the redraw that shows it (holding j/k, scrolling, word
# motions, typing, searching, moving over closed folds), idle CPU, timers
# and the handlers each keystroke runs. Runs the real config, with its
# language servers, inside a terminal so it redraws as on screen.
#
#   tests/bench/run.sh                 # big generated Go, Rust and TSX files
#   tests/bench/run.sh path/to/file    # your own files, read but never written
#   tests/bench/run.sh --keep ...      # keep the work dir (profiles, logs)
#
# Everything the editor writes (sessions, folds, undo) goes to a temporary
# state dir, removed at the end.
set -u
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
keep=
if [[ ${1-} == --keep ]]; then keep=1; shift; fi

work=$(mktemp -d "${TMPDIR:-/tmp}/nvim-bench.XXXXXX") || work=
case $work in */nvim-bench.*) ;; *) echo "bench: no temporary directory" >&2; exit 2 ;; esac
# a short socket path: unix sockets cap theirs near 100 bytes
sock=/tmp/nvim-bench-$$.sock
cleanup() {
  rm -f "$sock"
  if [[ -n $keep ]]; then echo "kept: $work"; else rm -rf "$work"; fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP

cp -R "$root/tests/fixtures/." "$work/"
files=()
for f in "$@"; do files+=("$(cd "$(dirname "$f")" && pwd)/$(basename "$f")"); done
nvim --clean --headless -l "$here/driver.lua" "$work" "$sock" "${files[@]}"
