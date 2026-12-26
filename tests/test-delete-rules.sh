#!/bin/bash
# Runs the delete commands written in the mac and linux SKILL.md files against folders with special
# names, and checks that only the named folder goes. macOS and Linux; Bash 3.2; no dependencies.
# Every delete here happens inside one mktemp folder.

set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PASS_COUNT=0
FAIL_COUNT=0
SANDBOX="$(mktemp -d "${TMPDIR:-/tmp}/delete-rules.XXXXXX")" || exit 1
SANDBOX="$(cd "$SANDBOX" && pwd -P)"
trap 'rm -rf -- "$SANDBOX"' EXIT

check() { # name command...
  local name="$1"
  shift
  if "$@"; then
    PASS_COUNT=$((PASS_COUNT + 1))
    printf 'PASS: %s\n' "$name"
  else
    FAIL_COUNT=$((FAIL_COUNT + 1))
    printf 'FAIL: %s\n' "$name"
  fi
}

has() { grep -qF -- "$2" "$1"; }                 # file text
section_has() { # file step text
  awk -v n="$2" '/^## /{on = ($2 == n ".")} on' "$1" | grep -qF -- "$3"
}
no_double_quoted_placeholder() { # file
  local hits
  hits="$(grep -noE '(^|[^a-z])(ls|rm|du|find|plutil|launchctl|pgrep|grep|snap|command|check-app)( [^`"|]*)? "[^"]*<[^>]+>[^"]*"' "$1")"
  [ -z "$hits" ] || { printf '%s\n' "$hits"; return 1; }
}

# A path as the "Quoting" section says: single quotes, and ' written as '\''
quote_path() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }

fixture() { # folder-name -> sets PARENT and TARGET
  PARENT="$(mktemp -d "$SANDBOX/case.XXXXXX")/Downloads"
  TARGET="$PARENT/$1"
  mkdir -p "$TARGET" "$PARENT/keep"
  : >"$TARGET/file"
  : >"$PARENT/keep/file"
}

only_target_deleted() { # shell folder-name
  local quoted listed
  fixture "$2"
  quoted="$(quote_path "$TARGET")"
  listed="$(cd "$SANDBOX" && "$1" -c "ls -ld $quoted")"
  case "$listed" in *"$TARGET") ;; *) printf 'ls shows: %s\n' "$listed"; return 1 ;; esac
  (cd "$SANDBOX" && "$1" -c "rm -rf -- $quoted")
  [ ! -e "$TARGET" ] && [ -f "$PARENT/keep/file" ] && [ ! -e "$SANDBOX/ran" ]
}

double_quotes_delete_parent() { # shows that these fixtures would catch the old rule
  fixture '$old'
  bash -c "unset old; rm -rf -- \"$TARGET\""
  [ ! -e "$PARENT" ]
}

finds_local_history() { # find command template from the skill
  local cache="$SANDBOX/caches $RANDOM"
  mkdir -p "$cache/JetBrains/IntelliJIdea2026.3/LocalHistory" "$cache/pip/http"
  [ -n "$(bash -c "${1/<full path>/$cache/JetBrains}")" ] &&
    [ -n "$(bash -c "${1/<full path>/$cache/JetBrains/IntelliJIdea2026.3}")" ] &&
    [ -z "$(bash -c "${1/<full path>/$cache/pip}")" ]
}

check 'control: a double-quoted path with $ deletes the parent folder' double_quotes_delete_parent

for os in mac linux; do
  SKILL="$ROOT/skills/$os-cleanup/SKILL.md"
  check "$os: show rule uses single quotes" has "$SKILL" "\`ls -ld '<full path>'\`"
  check "$os: delete rule uses single quotes" has "$SKILL" "\`rm -rf -- '<full path>'\`"
  check "$os: link rule uses single quotes" has "$SKILL" "\`rm -- '<full path>'\`"
  check "$os: rule for ' in a name" has "$SKILL" "\`'\\''\`"
  check "$os: no placeholder in double quotes" no_double_quoted_placeholder "$SKILL"
  for text in JetBrains AndroidStudio LocalHistory; do
    check "$os: step 3 skips $text" section_has "$SKILL" 3 "$text"
  done
  check "$os: step 5 asks before Local History" section_has "$SKILL" 5 'deletes Local History'
  FIND_RULE="$(grep -oE "find '<full path>'[^\`]*LocalHistory" "$SKILL" | head -1)"
  check "$os: find command detects Local History only" finds_local_history "$FIND_RULE"
done

for shell in bash zsh sh; do
  command -v "$shell" >/dev/null 2>&1 || { printf 'INFO: %s not installed\n' "$shell"; continue; }
  for name in '$old' '$HOME' '$(touch ran)' '`touch ran`' "it's" "'" 'say "hi"' 'a b' 'a&b;c' '*' 'a!b' 'back\slash' '-rf' '~'; do
    check "$shell deletes only [$name]" only_target_deleted "$shell" "$name"
  done
done

printf 'Summary: %s passed, %s failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
