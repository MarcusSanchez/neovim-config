#!/usr/bin/env bash
# Headless regression suite for the custom behaviour in this config.
# Needs gopls, rust-analyzer and buf on PATH (mason installs them).
#
#   tests/run.sh          # everything
#   tests/run.sh go       # one suite (the names are in `suites` below)
#
# Each suite drives a real nvim with this config against a fixture project
# and prints PASS/FAIL lines. Fixtures are copied to a temp dir first: the
# repo's own path contains "tests/", which lua/util/noise.lua treats as test
# code, and cargo/gopls scratch output stays out of the tree.
set -u
here=$(cd "$(dirname "$0")" && pwd)
suites="go rust session copilot proto scroll keys comment"
want=${1:-all}
if [[ $want != all ]] && ! grep -qw -- "$want" <<< "$suites"; then
  echo "usage: tests/run.sh [all | $(echo $suites | tr ' ' '|')]" >&2; exit 2
fi
work=$(mktemp -d "${TMPDIR:-/tmp}/nvim-tests.XXXXXX")
trap 'rm -rf "$work"' EXIT
cp -R "$here/fixtures/." "$work/"
status=0
# every suite's nvim state (sessions, shada, swap) goes to the
# temp dir, never the real ~/.local/state
export XDG_STATE_HOME="$work/state"

timed() { # cwd, file to open (may be empty), lua script: a headless nvim,
  # killed after 180s (portable: macOS ships no `timeout`)
  local cwd=$1 file=$2 script=$3
  (cd "$cwd" && exec nvim --headless ${file:+"$file"} -c "luafile $script" >/dev/null 2>&1) &
  local pid=$!
  for _ in $(seq 1 180); do kill -0 "$pid" 2>/dev/null || break; sleep 1; done
  kill -9 "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
}

run() { # name, cwd, file to open, lua script, result log [, keep]
  local name=$1 cwd=$2 file=$3 script=$4 log=$5
  # never report a stale log as this run's — unless a first pass just
  # wrote it and this pass appends to it
  [[ ${6:-} == keep ]] || rm -f "$log"
  timed "$cwd" "$file" "$script"
  echo "== $name"
  if [[ -f $log ]]; then
    cat "$log"
    grep -qE '^(FAIL|ERROR|TIMEOUT)' "$log" && status=1
    grep -qx 'DONE' "$log" || status=1
  else
    echo "no result written"; status=1
  fi
}

[[ $want == all || $want == go ]] && run go "$work/go" main.go "$here/go.lua" "$work/go/result.log"
[[ $want == all || $want == rust ]] && run rust "$work/rust" src/lib.rs "$here/rust.lua" "$work/rust/src/result.log"
if [[ $want == all || $want == session ]]; then
  # its own state dir: other suites' exits save sessions for the fixture dirs
  export XDG_STATE_HOME="$work/state-session" SESSION_PASS=1
  rm -f "$work/go/result.log" "$work/go/session.path"
  timed "$work/go" "" "$here/session.lua"
  SESSION_PASS=2 run session "$work/go" "" "$here/session.lua" "$work/go/result.log" keep
  # pass 2 quits with no file open: that forgets the directory's session
  # (pass 2 wrote the session file's path, as util/session computes it)
  sess=$(cat "$work/go/session.path" 2>/dev/null)
  if [[ -z $sess ]]; then echo "FAIL pass 2: no session file path recorded"; status=1
  elif [[ -f $sess ]]; then echo "FAIL pass 2: quitting with no file open forgets the session: file still there"; status=1
  else echo "PASS pass 2: quitting with no file open forgets the session"; fi
  unset SESSION_PASS
  export XDG_STATE_HOME="$work/state"
fi
if [[ $want == all || $want == copilot ]]; then
  # a fake orphaned server (argv carries the server path; its parent exits so
  # launchd adopts it) for the startup reaper; then the real nvim is SIGKILLed
  # and the real server must die with it
  ( bash -c 'exec -a "FAKE-ORPHAN '"$here"'/../x/copilot.lua/copilot/js/language-server.js" sleep 300' >/dev/null 2>&1 & )
  sleep 1
  rm -f "$work/go/ready" "$work/go/server.pid" "$work/go/result.log"
  (cd "$work/go" && exec nvim --headless main.go -c "luafile $here/copilot.lua" >/dev/null 2>&1) &
  nvpid=$!
  for _ in $(seq 1 90); do [[ -f $work/go/ready ]] && break; sleep 1; done
  echo "== copilot"
  if [[ -f $work/go/result.log ]]; then cat "$work/go/result.log"; else echo "no result written"; status=1; fi
  kill -9 "$nvpid" 2>/dev/null; wait "$nvpid" 2>/dev/null
  srv=$(cat "$work/go/server.pid" 2>/dev/null)
  if [[ -n $srv ]]; then
    gone=""
    for i in $(seq 1 15); do kill -0 "$srv" 2>/dev/null || { gone=$i; break; }; sleep 1; done
    if [[ -n $gone ]]; then echo "PASS server died after nvim was SIGKILLed (~${gone}s)"; else echo "FAIL server SURVIVED nvim's SIGKILL"; status=1; kill -9 "$srv"; fi
  else
    echo "FAIL no server pid recorded"; status=1
  fi
  pkill -f 'FAKE-ORPHAN' 2>/dev/null
  grep -qE '^(FAIL|ERROR|TIMEOUT)' "$work/go/result.log" 2>/dev/null && status=1
fi
[[ $want == all || $want == proto ]] && run proto "$work/proto" acme/v1/user.proto "$here/proto.lua" "$work/proto/result.log"
if [[ $want == all || $want == scroll || $want == keys || $want == comment ]]; then
  [[ $want == all || $want == scroll ]] && run scroll "$work" long.txt "$here/scroll.lua" "$work/result.log"
  [[ $want == all || $want == keys ]] && run keys "$work" long.txt "$here/keys.lua" "$work/result.log"
  [[ $want == all || $want == comment ]] && run comment "$work" long.txt "$here/comment.lua" "$work/result.log"
fi
exit $status
