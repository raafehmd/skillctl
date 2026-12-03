#!/usr/bin/env bash
# Tests for skillctl. Everything runs inside a throwaway sandbox from mktemp -d:
# fake HOME, fake library, fake projects, and a stub npx that only records its args.
set -uo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
SKILLCTL="$ROOT/bin/skillctl"
REAL_HOME="$HOME"

SB=$(mktemp -d)
cleanup() {
  case "$SB" in
    /*/*) rm -rf "$SB" ;;
  esac
}
trap cleanup EXIT

export HOME="$SB/home"
export SKILLCTL_LIB="$HOME/.agents/skills"
export SKILLCTL_GLOBAL="$HOME/.claude/skills"
export SKILLCTL_PROJECTS="$HOME/projects"
export PATH="$SB/bin:$PATH"
export GIT_CEILING_DIRECTORIES="$SB"
LIB="$SKILLCTL_LIB"
GLOBAL="$SKILLCTL_GLOBAL"
PROJECTS="$SKILLCTL_PROJECTS"
NPXLOG="$SB/npx.log"

# Refuse to continue unless every path we touch is inside the sandbox.
guard() {
  local v
  for v in "$HOME" "$SKILLCTL_LIB" "$SKILLCTL_GLOBAL" "$SKILLCTL_PROJECTS" "$PWD/"; do
    case "$v" in
      "$SB"/*) ;;
      *) echo "ABORT: $v is outside sandbox $SB" >&2; exit 2 ;;
    esac
  done
  [ "$HOME" != "$REAL_HOME" ] || { echo "ABORT: HOME is the real HOME" >&2; exit 2; }
}

# Fresh sandbox state: library with alpha, beta, gamma; global with synced/; stub npx.
reset() {
  cd "$SB" || exit 2
  guard
  rm -rf "$HOME" "${SB:?}/bin" "$NPXLOG"
  mkdir -p "$LIB" "$GLOBAL/synced" "$PROJECTS" "$SB/bin"
  local s
  for s in alpha beta gamma; do
    mkdir -p "$LIB/$s"
    echo "# $s" > "$LIB/$s/SKILL.md"
  done
  echo "do not touch" > "$GLOBAL/synced/keep.txt"
  cat > "$SB/bin/npx" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "$NPXLOG"
EOF
  chmod +x "$SB/bin/npx"
  touch "$NPXLOG"
}

# Create a project dir and cd into it.
project() {
  mkdir -p "$PROJECTS/$1"
  cd "$PROJECTS/$1" || exit 2
  guard
}

# Run skillctl; sets OUT, ERR, RC.
run() {
  guard
  OUT=$("$SKILLCTL" "$@" 2>"$SB/err")
  RC=$?
  ERR=$(cat "$SB/err")
}

snapshot() {
  find "$GLOBAL" "$LIB" -printf '%p %y %l\n' | sort
}

PASSED=0
FAILED=0
# Usage: <condition>; check "name" $?
check() {
  local name="$1"
  if [ "$2" = 0 ]; then
    echo "PASS  $name"; PASSED=$((PASSED + 1))
  else
    echo "FAIL  $name"; FAILED=$((FAILED + 1))
    echo "      rc=$RC"
    echo "      out: ${OUT//$'\n'/$'\n'           }"
    echo "      err: ${ERR//$'\n'/$'\n'           }"
  fi
}

has() { [[ "$1" == *"$2"* ]]; }
NL=$'\n'

# ---------- cli ----------
reset; project cli
run --help;  [ "$RC" = 0 ] && has "$OUT" "skillctl add"; check "help: --help exits 0, usage on stdout" $?
run help;    [ "$RC" = 0 ] && has "$OUT" "skillctl add"; check "help: help exits 0" $?
run;         [ "$RC" = 1 ] && [ -z "$OUT" ] && has "$ERR" "skillctl add"; check "cli: no args exits 1, usage on stderr" $?
run bogus;   [ "$RC" = 1 ] && has "$ERR" "skillctl add"; check "cli: unknown command exits 1" $?

# ---------- list ----------
reset; project app
mkdir -p .claude/skills
ln -s "$LIB/alpha" .claude/skills/alpha
ln -s "$LIB/ghost" .claude/skills/ghost
ln -s "$LIB/beta" "$GLOBAL/beta"
mkdir -p "$GLOBAL/my skill"; echo x > "$GLOBAL/my skill/SKILL.md"
run list
has "$OUT" "linked in $PWD (1):${NL}  alpha"; check "list: linked group" $?
has "$OUT" "available in library (2):${NL}  beta${NL}  gamma"; check "list: available group" $?
has "$OUT" "broken links (run: skillctl remove <name>):${NL}  ghost"; check "list: broken link listed" $?
has "$OUT" "global leftovers" && has "$OUT" "  $GLOBAL/beta"; check "list: global leftovers listed" $?
has "$OUT" "  $GLOBAL/my skill"; check "list: leftover path with space on one line" $?
project empty
run list
has "$OUT" "(0):${NL}  (none)"; check "list: (none) for empty group" $?

# ---------- add ----------
reset; project app
run add alpha
[ "$RC" = 0 ] && [ "$(readlink .claude/skills/alpha)" = "$LIB/alpha" ]; check "add: links skill" $?
run add alpha
[ "$RC" = 0 ] && has "$OUT" "already linked: alpha" && [ "$(readlink .claude/skills/alpha)" = "$LIB/alpha" ]; check "add: second run is a no-op" $?
[ -z "$ERR" ] && [ ! -e .git ]; check "add: no error outside git" $?
run add nope
[ "$RC" = 1 ] && [ ! -e .claude/skills/nope ]; check "add: unknown name exits 1" $?
mkdir .claude/skills/beta; echo mine > .claude/skills/beta/file
run add beta
[ "$RC" = 1 ] && [ ! -L .claude/skills/beta ] && [ -f .claude/skills/beta/file ]; check "add: real dir in the way left alone" $?
run add ../alpha
[ "$RC" = 1 ] && has "$ERR" "bad name"; check "add: bad name rejected" $?
project repo
git init -q .
run add alpha
run add gamma
[ "$(grep -cxF ".claude/skills/" .git/info/exclude)" = 1 ]; check "add: .git/info/exclude entry written once" $?

# ---------- remove ----------
reset; project app
mkdir -p .claude/skills
ln -s "$LIB/alpha" .claude/skills/alpha
run remove alpha
[ "$RC" = 0 ] && [ ! -L .claude/skills/alpha ] && [ -f "$LIB/alpha/SKILL.md" ]; check "remove: unlinks, library untouched" $?
mkdir .claude/skills/beta
run remove beta
[ "$RC" = 1 ] && [ -d .claude/skills/beta ]; check "remove: refuses non-symlink" $?
run remove gamma
[ "$RC" = 0 ] && has "$OUT" "not linked: gamma"; check "remove: not linked is not an error" $?
run remove ..
[ "$RC" = 1 ] && has "$ERR" "bad name"; check "remove: bad name rejected" $?

# ---------- prune ----------
reset; project app
ln -s "$LIB/alpha" "$GLOBAL/alpha"
mkdir -p "$GLOBAL/delta"; echo "# delta" > "$GLOBAL/delta/SKILL.md"
mkdir -p "$GLOBAL/beta"; echo "# other beta" > "$GLOBAL/beta/SKILL.md"
before=$(snapshot)
run prune --dry-run
[ "$RC" = 0 ] && [ "$(snapshot)" = "$before" ] && has "$OUT" "would remove link"; check "prune: --dry-run deletes nothing" $?
run prune --dryrun
[ "$RC" = 1 ] && [ "$(snapshot)" = "$before" ] && has "$ERR" "usage"; check "prune: unknown arg exits 1, deletes nothing" $?
run prune --dry-run extra
[ "$RC" = 1 ] && [ "$(snapshot)" = "$before" ]; check "prune: extra arg after --dry-run exits 1" $?
run prune
[ "$RC" = 0 ] && [ ! -e "$GLOBAL/alpha" ] && [ ! -L "$GLOBAL/alpha" ] && [ -f "$LIB/alpha/SKILL.md" ]; check "prune: removes library symlink" $?
[ ! -e "$GLOBAL/delta" ] && [ "$(cat "$LIB/delta/SKILL.md")" = "# delta" ]; check "prune: moves real copy into library" $?
[ -f "$GLOBAL/beta/SKILL.md" ] && [ "$(cat "$LIB/beta/SKILL.md")" = "# beta" ] && has "$ERR" "skipped"; check "prune: skips real copy when library has the name" $?
[ "$(cat "$GLOBAL/synced/keep.txt")" = "do not touch" ] && [ "$(ls -A "$GLOBAL/synced")" = "keep.txt" ]; check "prune: synced/ untouched" $?

# ---------- install ----------
reset; project app
ln -s "$LIB/alpha" "$GLOBAL/alpha"
run install owner/repo --skill foo
[ "$RC" = 0 ] && [ "$(cat "$NPXLOG")" = "--yes skills add owner/repo --skill foo -g" ]; check "install: npx gets skills add <repo> ... -g" $?
[ ! -L "$GLOBAL/alpha" ] && has "$OUT" "removed link"; check "install: prune runs afterwards" $?
run install
[ "$RC" = 1 ]; check "install: no repo exits 1" $?

# ---------- uninstall ----------
reset
mkdir -p "$PROJECTS/my app/.claude/skills"
ln -s "$LIB/alpha" "$PROJECTS/my app/.claude/skills/alpha"
project here
mkdir -p .claude/skills
ln -s "$LIB/alpha" .claude/skills/alpha
run uninstall alpha -y
[ "$RC" = 0 ] && [ ! -e "$LIB/alpha" ] && has "$OUT" "uninstalled: alpha"; check "uninstall: -y removes library copy via fallback" $?
[ "$(cat "$NPXLOG")" = "--yes skills remove alpha -g -y" ]; check "uninstall: calls npx skills remove" $?
[ ! -L .claude/skills/alpha ]; check "uninstall: unlinks this project" $?
has "$OUT" "  $PROJECTS/my app/.claude/skills/alpha"; check "uninstall: lists other project (path with space)" $?
! has "$OUT" "  $PROJECTS/here/"; check "uninstall: does not list this project" $?
before=$(snapshot)
for bad in .. . a/b ""; do
  run uninstall "$bad" -y
  [ "$RC" = 1 ] && has "$ERR" "bad name" && [ "$(snapshot)" = "$before" ]; check "uninstall: bad name '$bad' rejected" $?
done
guard
OUT=$(setsid -w "$SKILLCTL" uninstall beta </dev/null 2>"$SB/err"); RC=$?; ERR=$(cat "$SB/err")
[ "$RC" = 1 ] && has "$ERR" "no terminal: pass -y to confirm" && [ -f "$LIB/beta/SKILL.md" ]; check "uninstall: no tty without -y exits 1" $?

echo
echo "passed: $PASSED  failed: $FAILED"
[ "$FAILED" = 0 ]
