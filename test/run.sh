#!/bin/bash
# Tests for scripts/relocate. The "other machine" is a second home directory behind a fake ssh.
set -uo pipefail
SCRIPT=$(cd "$(dirname "$0")/.." && pwd)/scripts/relocate; ROOT=$(mktemp -d); trap 'rm -rf "$ROOT"' EXIT
unset XDG_STATE_HOME CLAUDE_CODE_SESSION_ID; export GIT_CONFIG_GLOBAL=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com

setup() {  # a project, some Claude history, and fake ssh, screen, claude and docker
  BOX=$ROOT/$1; P="$BOX/near/work/${2:-demo}"; mkdir -p "$BOX/near/work" "$BOX/far" "$BOX/bin" "$BOX/docker"/{container,image,volume,network}
  export BOX HOME=$BOX/near PATH="$BOX/bin:$PATH" RELOCATE_SSH=$BOX/bin/ssh; : > "$BOX/screens"
  cat > "$BOX/bin/ssh" <<'S'
#!/bin/bash
while [ "$1" = -o ]; do shift 2; done; host=$1; shift; [ "$host" = other ] || exit 255
export HOME=$BOX/far; cd; bash -c "$*"; rc=$?
if [ -e "$BOX/corrupt" ] && [[ $* == *xpf* ]]; then echo X >> "$(ls -d "$BOX"/far/work/.relocate-incoming.*)/a.txt"; fi; exit $rc
S
  cat > "$BOX/bin/screen" <<'S'
#!/bin/bash
if [ "$1" = -ls ]; then sed 's/.*/\t1.&\t(Detached)/' "$BOX/screens"; else while [ "$1" != -dmS ]; do shift; done; echo "$2" >> "$BOX/screens"; shift 2; "$@" </dev/null >/dev/null 2>&1; fi  # run it, to prove the quoting survives
S
  cat > "$BOX/bin/docker" <<'S'
#!/bin/bash
case $1 in info) exit 0;; ps) exit 0;; stop) exit 0;; esac
f=$BOX/docker/$1/$3; [ -e "$f" ] || exit 1
[ "$2" = inspect ] && exit 0
[ "$2" = rm ] && { [ ! -s "$f" ] || { echo "in use" >&2; exit 1; }; rm "$f"; }
S
  printf '#!/bin/bash\n{ pwd; printf "%%s\\n" "$@"; } > "$BOX/launched"\n' > "$BOX/bin/claude"; chmod +x "$BOX/bin"/*; echo "PATH=$BOX/bin:\$PATH" > "$BOX/far/.profile"
  mkdir -p "$P/src/a b"; cd "$P" || exit 1; git init -q -b main .; printf 'target/\ndata/\n.env\n' > .gitignore
  echo hi > a.txt; echo x > "src/a b/it's \$odd.txt"; ln -s /nowhere dangling; echo S=1 > .env; chmod 600 .env
  git add -A; git commit -qm one; echo dirty >> a.txt; mkdir empty target data; echo keep > data/results
  printf 'Signature: 8a477f597d28d172789f06886806bc55\n# created by cargo\n' > target/CACHEDIR.TAG; mkdir target/debug
  K=$HOME/.claude/projects/$(printf %s "$P" | sed 's/[^A-Za-z0-9]/-/g'); mkdir -p "$K/memory"; echo '{}' > "$K/sess-0001.jsonl"; echo new > "$K/memory/m.md"
  "$SCRIPT" folders > "$BOX/folders"; echo target > .relocate/exclude; echo notes > .relocate/handoff.md
  F=$BOX/far/work/${2:-demo}
}
r()  { "$SCRIPT" "$@" > "$BOX/out" 2>&1; }
ok() { local d=$1; shift; if "$@"; then echo "PASS $d"; else echo "FAIL $d"; sed 's/^/   | /' "$BOX/out" 2>/dev/null; fi; }
no() { local d=$1 want=$2; shift 2; if r "$@"; then echo "FAIL $d (it succeeded)"; elif grep -q -- "$want" "$BOX/out"; then echo "PASS $d"; else echo "FAIL $d (wrong reason)"; sed 's/^/   | /' "$BOX/out"; fi; }
bg() { (setsid "$@" >/dev/null 2>&1 & echo $! > "$BOX/pid"); sleep .4; }  # detached, so it isn't this session's child
ready() { cat "$HOME"/.local/state/relocate/*/id > "$F/.relocate/ready"; }
code() { r plan other "$@"; sed -n 's/^Approval code: //p' "$BOX/out"; }
has() { grep -q -- "$1" "${2:-$BOX/out}"; }

t_whole_move() { setup whole; touch "$BOX/docker/image/demo:1" "$BOX/docker/image/unrelated" "$BOX/docker/volume/demo-cache"; printf 'image demo:1\nvolume demo-cache\n' > .relocate/docker
  ok "check passes" r check other; ok "check changes nothing" [ ! -e "$BOX/far/work" ]
  ok "send works" r send other
  ok "files, links, modes and empty folders arrive" eval '[ -f "$F/src/a b/it'"'"'s \$odd.txt" ] && [ -L "$F/dangling" ] && [ -d "$F/empty" ] && [ "$(stat -c %a "$F/.env")" = 600 ] && [ -f "$F/data/results" ]'
  ok "skipped folder stays behind" [ ! -e "$F/target" ]; ok "uncommitted work arrives" grep -q dirty "$F/a.txt"
  ok "history arrives" eval 'cat "$BOX"/far/.claude/projects/*/sess-0001.jsonl >/dev/null'
  ok "replacement is told about the handoff and its ID" eval 'has handoff.md "$BOX/launched" && has "$(cat "$HOME"/.local/state/relocate/*/id)" "$BOX/launched"'
  r status other; ok "status is WAITING at first" has '^WAITING'
  no "no plan code before confirmation" "hasn't confirmed" plan other; no "no cleaning before confirmation" "hasn't confirmed" clean other --approved x
  echo "need x" > "$F/.relocate/needs.md"; r status other; ok "status passes on what's needed" has 'need x'
  echo wrong-id > "$F/.relocate/ready"; no "a confirmation for another move doesn't count" "hasn't confirmed" plan other
  ready; r status other; ok "status is READY" has '^READY'; C=$(code); ok "plan lists volume as data" has 'volume demo-cache  <- may hold data'
  no "clean needs approval" "show the user the plan" clean other; no "clean refuses a wrong code" "plan has changed" clean other --approved 0000000000
  ok "clean works" r clean other --approved "$C"; ok "project is deleted" [ ! -e "$P" ]
  ok "only listed docker items go" eval '[ ! -e "$BOX/docker/image/demo:1" ] && [ ! -e "$BOX/docker/volume/demo-cache" ] && [ -e "$BOX/docker/image/unrelated" ]'
  ok "history stays here" [ -f "$K/sess-0001.jsonl" ]; echo last >> "$K/sess-0001.jsonl"; cd /
  ok "finish works after deletion" r finish other --session sess-0001 --project "$P"; ok "last lines arrive" eval 'grep -q last "$BOX"/far/.claude/projects/*/sess-0001.jsonl'; }
t_changes() { setup changes; r send other --no-launch; ready; git status >/dev/null; touch a.txt; git status >/dev/null
  ok "git status doesn't count as a change" [ -n "$(code)" ]
  echo more > late.txt; no "a new file blocks cleaning" "changed after the copy: late.txt" plan other; rm late.txt
  echo more >> data/results; no "a changed ignored file blocks cleaning" "data/results" plan other; }
t_by_hand() { setup hand; r send other --no-launch; ready  # detached: no Claude process above it to hide the script's own children
  cd /; (cd "$P" && setsid "$SCRIPT" plan other > "$BOX/out" 2>&1 &); for _ in $(seq 40); do grep -qE '^Approval|NOT READY' "$BOX/out" && break; sleep .25; done; sleep .3
  ok "works from a plain terminal, outside Claude" has '^Approval code'; }
t_commits() { setup commits; r send other --no-launch; ready; rm -rf "$F/.git"; git init -q "$F"; no "missing commits block cleaning" "missing some commits" plan other; }
t_corrupt() { setup corrupt; touch "$BOX/corrupt"; no "a corrupted copy is caught" "doesn't match" send other --no-launch
  ok "and leaves nothing there" [ -z "$(ls -A "$BOX/far/work")" ]; ok "and nothing changes here" grep -q dirty a.txt; }
t_skips() { setup skips; echo data > .relocate/exclude; ok "unrecognised skip is allowed" r check other; ok "but warned about" has 'WARNING'
  r send other --no-launch; ready; C=$(code); ok "and listed as the only copy" has 'ONLY COPY, will be lost: data'
  touch "$BOX/docker/volume/v"; echo 'volume v' > .relocate/docker; no "approval dies if the plan changes" "plan has changed" clean other --approved "$C"; ok "nothing was deleted" [ -d "$P" ]; }
t_bad_input() { setup bad; for e in src ../x '*.log' .git /etc; do echo "$e" > .relocate/exclude; no "exclude refuses $e" "relocate/exclude" check other; done; : > .relocate/exclude
  touch -d '2 days ago' .relocate/handoff.md; no "stale handoff refused" "over a day old" check other; rm .relocate/handoff.md; no "missing handoff refused" "handoff.md first" check other; echo n > .relocate/handoff.md
  no "unreachable host refused" "can't ssh" check nowhere; no "option as host refused" "unknown option" check -oProxyCommand=x
  no "outside home refused" "isn't inside your home" check other --project /tmp; no "home itself refused" "isn't inside your home" check other --project "$HOME"; no "hidden folder refused" "hidden folder" check other --project "$HOME/.claude"
  ln -s "$P" "$HOME/work/link"; no "symlink refused" "symlink" check other --project "$HOME/work/link"
  git worktree add -q "$HOME/work/wt"; no "outside worktree refused" "left behind" check other; no "being a worktree refused" "git worktree" check other --project "$HOME/work/wt"; git worktree remove --force "$HOME/work/wt"
  mkdir -p "$F"; no "existing destination refused" "already exists" check other; }
t_live() { setup live; cp /usr/bin/perl "$BOX/claude"; mkdir -p "$BOX/claude-x/claude/versions"; cp /usr/bin/perl "$BOX/claude-x/claude/versions/9.9.9"
  bg "$BOX/claude" -e 'sleep 30'; no "another claude blocks" "another Claude session" check other; kill "$(cat "$BOX/pid")"
  bg "$BOX/claude-x/claude/versions/9.9.9" -e 'sleep 30'; no "a background agent blocks" "another Claude session" check other; kill "$(cat "$BOX/pid")"
  "$BOX/claude" -e 'exit(system(@ARGV)>>8)' "$SCRIPT" check other > "$BOX/out" 2>&1; ok "the session's own process doesn't block" [ $? = 0 ]
  r send other --no-launch; ready; bg sleep 30; no "a running process blocks cleaning" "still running in the project" plan other; kill "$(cat "$BOX/pid")"; }
t_park() { setup park "my demo"; ok "paths with spaces work" r send other; ready; C=$(code --park); no "a park code can't delete" "plan has changed" clean other --approved "$C"
  ok "replacement starts in the project" eval '[ "$(head -1 "$BOX/launched")" = "$F" ]'
  ok "park works" r clean other --park --approved "$C"; ok "project is renamed" [ -f "$P-x/a.txt" ]; }
t_docker() { setup docker; echo busy > "$BOX/docker/image/shared"; echo 'image shared' > .relocate/docker; r send other --no-launch; ready; C=$(code); r clean other --approved "$C"; ok "docker item in use is kept" eval 'has "kept docker image shared" && [ -e "$BOX/docker/image/shared" ]'
  setup docker2; echo 'system prune' > .relocate/docker; r send other --no-launch; ready; no "other docker commands refused" "bad line in .relocate/docker" plan other; }
t_return() { setup return; fk=$BOX/far/.claude/projects/$(printf %s "$F" | sed 's/[^A-Za-z0-9]/-/g'); mkdir -p "$fk/memory"; echo old > "$fk/memory/m.md"; echo o > "$fk/other.jsonl"
  ok "moving onto older history works" r send other; ok "newer memory wins, old is backed up" eval '[ "$(cat "$fk/memory/m.md")" = new ] && [ "$(cat "$BOX"/far/.claude/relocate-backups/*/memory/m.md)" = old ]'
  ok "unrelated history is kept" [ -f "$fk/other.jsonl" ]; ok "replacement is told to merge" has "older memory files" "$BOX/launched"; }

tests=$(declare -F | sed -n 's/^declare -f \(t_\)/\1/p')
for t in $tests; do ( $t ) > "$ROOT/$t.log" 2>&1 & done; wait
for t in $tests; do echo "# ${t#t_}"; cat "$ROOT/$t.log"; done > "$ROOT/all"; grep -v '^PASS' "$ROOT/all"
p=$(grep -c '^PASS' "$ROOT/all"); f=$(grep -c '^FAIL' "$ROOT/all"); echo "$p passed, $f failed"; [ "$f" = 0 ] && [ "$p" -ge 60 ]
