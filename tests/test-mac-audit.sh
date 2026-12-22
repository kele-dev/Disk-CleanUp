#!/bin/bash
# Runtime tests for skills/mac-cleanup/scripts/audit.sh. macOS only; no external dependencies.
# All fixtures live under one mktemp folder, and the script under test always runs with HOME set there.

if [ "$(uname -s)" != "Darwin" ]; then
  printf 'SKIP: macOS audit tests: uname is not Darwin\n'
  printf 'Summary: 0 passed, 0 failed, 1 skipped\n'
  exit 0
fi

set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
AUDIT="${AUDIT_SH:-$ROOT/skills/mac-cleanup/scripts/audit.sh}"

PASS_COUNT=0
FAIL_COUNT=0
SKIP_COUNT=0

pass() {
  PASS_COUNT=$((PASS_COUNT + 1))
  printf 'PASS: %s\n' "$1"
}

fail() {
  FAIL_COUNT=$((FAIL_COUNT + 1))
  printf 'FAIL: %s: %s\n' "$1" "$2"
}

skip() {
  SKIP_COUNT=$((SKIP_COUNT + 1))
  printf 'SKIP: %s: %s\n' "$1" "$2"
}

expect_eq() { # name expected actual
  if [ "$2" = "$3" ]; then pass "$1"; else fail "$1" "expected [$2] got [$3]"; fi
}

expect_contains() { # name needle haystack
  case "$3" in
    *"$2"*) pass "$1" ;;
    *) fail "$1" "missing [$2]" ;;
  esac
}

expect_not_contains() { # name needle haystack
  case "$3" in
    *"$2"*) fail "$1" "unexpected [$2]" ;;
    *) pass "$1" ;;
  esac
}

json_valid() { # name output
  if printf '%s\n' "$2" | plutil -convert xml1 -o /dev/null - >/dev/null 2>&1; then
    pass "$1"
  else
    fail "$1" "output is not valid JSON"
  fi
}

# plutil cannot read JSON null, so duplicates output with a null page count is checked with null read as 0.
json_plist() { # output -> same JSON with null replaced by 0
  printf '%s\n' "$1" | sed 's/:null\([,}]\)/:0\1/g'
}

json_valid_nulls() { # name output
  json_valid "$1" "$(json_plist "$2")"
}

ca_verdict() { # name expected json
  local v
  if ! printf '%s\n' "$3" | plutil -convert xml1 -o /dev/null - >/dev/null 2>&1; then
    fail "$1" "output is not valid JSON"
    return
  fi
  v="$(printf '%s\n' "$3" | plutil -extract verdict raw -o - - 2>/dev/null)"
  expect_eq "$1" "$2" "$v"
}

TMP_ROOT=""

cleanup() {
  if [ -n "$TMP_ROOT" ]; then
    chmod -R u+rwx "$TMP_ROOT" 2>/dev/null
    rm -rf "$TMP_ROOT"
  fi
}
trap cleanup EXIT

TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/mac-audit.XXXXXX")"
if [ -z "$TMP_ROOT" ]; then
  printf 'FAIL: setup: mktemp failed\n'
  exit 1
fi

FIX_HOME="$TMP_ROOT/home"
STUB_DIR="$TMP_ROOT/stubs"
mkdir -p "$FIX_HOME" "$STUB_DIR"

cat > "$STUB_DIR/mdfind" <<'STUB'
#!/bin/sh
printf '%s\n' "$STUB_MDFIND_OUT"
exit "${STUB_MDFIND_RC:-0}"
STUB
cat > "$STUB_DIR/mdutil" <<'STUB'
#!/bin/sh
printf '%s\n' "${STUB_MDUTIL_OUT:-Indexing enabled.}"
STUB
cat > "$STUB_DIR/brew" <<'STUB'
#!/bin/sh
printf '%s\n' "$STUB_BREW_OUT"
exit "${STUB_BREW_RC:-0}"
STUB
cat > "$STUB_DIR/ps" <<'STUB'
#!/bin/sh
printf '%s\n' "${STUB_PS_OUT:-1 /sbin/launchd}"
STUB
cat > "$STUB_DIR/mdls" <<'STUB'
#!/bin/sh
printf '%s\n' 7
STUB
chmod 755 "$STUB_DIR"/*

run_audit() { # args; always uses the fixture home
  HOME="$FIX_HOME" /bin/bash "$AUDIT" "$@"
}

# Stub variables are passed per call, so no case inherits another case's stub state.
ca_reset() {
  CA_HOME="$FIX_HOME"
  CA_MDFIND_OUT=""
  CA_MDFIND_RC="0"
  CA_MDUTIL_OUT="Indexing enabled."
  CA_BREW_OUT=""
  CA_BREW_RC="0"
  CA_PS_OUT="1 /sbin/launchd"
}

ca_run() {
  env HOME="$CA_HOME" PATH="$STUB_DIR:$PATH" \
    STUB_MDFIND_OUT="$CA_MDFIND_OUT" STUB_MDFIND_RC="$CA_MDFIND_RC" \
    STUB_MDUTIL_OUT="$CA_MDUTIL_OUT" \
    STUB_BREW_OUT="$CA_BREW_OUT" STUB_BREW_RC="$CA_BREW_RC" \
    STUB_PS_OUT="$CA_PS_OUT" \
    /bin/bash "$AUDIT" check-app "$@"
}

new_home() { # name -> fixture home folder path
  local d="$TMP_ROOT/case-$1"
  mkdir -p "$d"
  printf '%s' "$d"
}

# check-app
ca_reset
CA_HOME="$(new_home 1)"
mkdir -p "$CA_HOME/Applications/Zqxtop.app"
ca_verdict "check-app 1 (app directly in ~/Applications)" INSTALLED "$(ca_run --json Zqxtop com.zqx.fake)"

ca_reset
CA_HOME="$(new_home 2)"
mkdir -p "$CA_HOME/Applications/JetBrains Toolbox/Zqxnested IDE.app"
ca_verdict "check-app 2 (app in vendor subfolder with space)" INSTALLED "$(ca_run --json Zqxnested com.zqx.fake)"

ca_reset
CA_HOME="$(new_home 3)"
mkdir -p "$CA_HOME/Applications/Vendor/Suite/Zqxdeep.app"
ca_verdict "check-app 3 (app two subfolders deep)" INSTALLED "$(ca_run --json Zqxdeep com.zqx.fake)"

ca_reset
CA_HOME="$(new_home 4)"
ca_verdict "check-app 4 (absent, bundle ID, indexing on)" NOT_FOUND "$(ca_run --json Zqxghost com.zqx.fake)"

ca_reset
CA_HOME="$(new_home 5)"
ca_verdict "check-app 5 (absent, no bundle ID)" AMBIGUOUS "$(ca_run --json Zqxghost)"

ca_reset
CA_HOME="$(new_home 6)"
CA_MDUTIL_OUT="Indexing disabled."
ca_verdict "check-app 6 (absent, indexing disabled)" AMBIGUOUS "$(ca_run --json Zqxghost com.zqx.fake)"

ca_reset
CA_HOME="$(new_home 7)"
CA_MDFIND_RC="1"
ca_verdict "check-app 7 (mdfind fails)" AMBIGUOUS "$(ca_run --json Zqxghost com.zqx.fake)"

ca_reset
CA_HOME="$(new_home 8)"
CA_MDFIND_OUT="/Applications/Zqxghost.app"
ca_verdict "check-app 8 (mdfind hit)" INSTALLED "$(ca_run --json Zqxghost com.zqx.fake)"

ca_reset
CA_HOME="$(new_home 9)"
ca_verdict "check-app 9 (invalid bundle ID)" AMBIGUOUS "$(ca_run --json Zqxghost "com.zqx' || 'x")"

ca_reset
CA_HOME="$(new_home 10)"
CA_BREW_RC="1"
ca_verdict "check-app 10 (brew list fails)" AMBIGUOUS "$(ca_run --json Zqxghost com.zqx.fake)"

ca_reset
CA_HOME="$(new_home 11)"
CA_BREW_OUT="zqxghost-cli"
ca_verdict "check-app 11 (brew hit)" INSTALLED "$(ca_run --json Zqxghost com.zqx.fake)"

ca_reset
CA_HOME="$(new_home 12)"
CA_PS_OUT="4242 Zqxghost"
ca_verdict "check-app 12 (running process hit)" INSTALLED "$(ca_run --json Zqxghost com.zqx.fake)"

ca_reset
CA_HOME="$(new_home 13)"
for weak_name in "ab" "Zq*" "Zq[x]" "   "; do
  ca_verdict "check-app 13 (weak name [$weak_name])" AMBIGUOUS "$(ca_run --json "$weak_name")"
done

if [ "$(id -u)" -eq 0 ]; then
  skip "check-app 14 (unreadable subfolder)" "running as root, chmod 000 does not block reads"
else
  ca_reset
  CA_HOME="$(new_home 14)"
  mkdir -p "$CA_HOME/Applications/Vendor/Zqxhidden.app"
  chmod 000 "$CA_HOME/Applications/Vendor"
  ca_verdict "check-app 14 (unreadable vendor subfolder)" AMBIGUOUS "$(ca_run --json Zqxhidden com.zqx.fake)"
fi

ca_reset
CA_HOME="$TMP_ROOT/Zqxhomename"
mkdir -p "$CA_HOME"
ca_verdict "check-app 15 (name equals home folder name)" NOT_FOUND "$(ca_run --json Zqxhomename com.zqx.fake)"

# baseline
baseline_text="$(run_audit baseline)"
expect_contains "baseline text has header" "=== Baseline (/) ===" "$baseline_text"
baseline_json="$(run_audit baseline --json)"
json_valid "baseline JSON is valid" "$baseline_json"
baseline_df="$(printf '%s\n' "$baseline_json" | plutil -extract df raw -o - - 2>/dev/null)"
if [ -n "$baseline_df" ]; then pass "baseline JSON df is non-empty"; else fail "baseline JSON df is non-empty" "df is empty"; fi

# measure
MEAS="$FIX_HOME/Zqx dir [a]"
mkdir -p "$MEAS"
head -c 3000000 /dev/zero > "$MEAS/big.bin"
head -c 100000 /dev/zero > "$MEAS/small.bin"
printf 'x' > "$MEAS/Zqx \"q\" \\x.txt"

measure_text="$(run_audit measure "$MEAS" 15)"
expect_contains "measure path with spaces and brackets" "Zqx dir [a]" "$measure_text"
measure_first="$(printf '%s\n' "$measure_text" | sed -n '2p')"
expect_contains "measure largest item comes first" "big.bin" "$measure_first"

measure_top1="$(run_audit measure "$MEAS" 1)"
expect_eq "measure top limits item count" 2 "$(printf '%s\n' "$measure_top1" | wc -l | tr -d ' ')"

priority_text="$(run_audit measure)"
expect_contains "measure priority mode without path" "Measure (priority)" "$priority_text"
run_audit measure >/dev/null 2>&1
expect_eq "measure priority mode exits 0" 0 "$?"

run_audit measure "$FIX_HOME/no-such-folder" >/dev/null 2>&1
expect_eq "measure missing path exits 1" 1 "$?"
run_audit measure "$MEAS" 0 >/dev/null 2>&1
expect_eq "measure top 0 exits 1" 1 "$?"
run_audit measure "$MEAS" abc >/dev/null 2>&1
expect_eq "measure top abc exits 1" 1 "$?"

json_valid "measure JSON valid with quote and backslash in name" "$(run_audit measure "$MEAS" 15 --json)"

REL="$FIX_HOME/rel"
mkdir -p "$REL/-dash"
printf 'x' > "$REL/-dash/f.txt"
measure_dash="$(cd "$REL" && run_audit measure -dash)"
expect_contains "measure relative -dash folder works" "Measure (drilldown): -dash" "$measure_dash"
(cd "$REL" && run_audit measure -dash) >/dev/null 2>&1
expect_eq "measure relative -dash exits 0" 0 "$?"

# duplicates
DUP="$FIX_HOME/dup"
mkdir -p "$DUP"
head -c 1100000 /dev/zero | tr '\0' 'A' > "$DUP/a.bin"
cp "$DUP/a.bin" "$DUP/b.bin"
head -c 1100000 /dev/zero | tr '\0' 'B' > "$DUP/c.bin"
head -c 1100000 /dev/zero | tr '\0' 'C' > "$DUP/d.bin"
head -c 1100000 /dev/zero | tr '\0' 'D' > "$DUP/Zqx report.txt"
head -c 1100000 /dev/zero | tr '\0' 'E' > "$DUP/Zqx report copy.txt"
head -c 10000 /dev/zero | tr '\0' 'F' > "$DUP/tiny.bin"
cp "$DUP/tiny.bin" "$DUP/tiny-copy.bin"

dup_text="$(run_audit duplicates "$DUP" 1)"
expect_eq "duplicates one hash group" 1 "$(printf '%s\n' "$dup_text" | grep -c '^  Hash ')"
expect_contains "duplicates identical file a.bin grouped" "/a.bin [" "$dup_text"
expect_contains "duplicates identical file b.bin grouped" "/b.bin [" "$dup_text"
expect_not_contains "duplicates same-size different content not exact (c.bin)" "/c.bin [" "$dup_text"
expect_not_contains "duplicates same-size different content not exact (d.bin)" "/d.bin [" "$dup_text"
dup_pairs="$(printf '%s\n' "$dup_text" | grep ' vs ')"
expect_contains "duplicates similar pair lists report.txt" "Zqx report.txt" "$dup_pairs"
expect_contains "duplicates similar pair lists report copy.txt" "Zqx report copy.txt" "$dup_pairs"
expect_not_contains "duplicates min_mb 1 hides small files" "tiny" "$dup_text"

run_audit duplicates "$DUP" abc >/dev/null 2>&1
expect_eq "duplicates min_mb abc exits 1" 1 "$?"
run_audit duplicates "$FIX_HOME/no-such-folder" >/dev/null 2>&1
expect_eq "duplicates missing folder exits 1" 1 "$?"

DJ="$FIX_HOME/dupjson"
mkdir -p "$DJ"
head -c 1100000 /dev/zero | tr '\0' 'G' > "$DJ/Zqx \"q\" \\y.bin"
cp "$DJ/Zqx \"q\" \\y.bin" "$DJ/Zqx \"q\" \\z.bin"
json_valid "duplicates JSON valid with quote and backslash in name" "$(run_audit duplicates "$DJ" 1 --json)"

dup_dash="$(cd "$REL" && run_audit duplicates -dash)"
expect_contains "duplicates relative -dash folder works" "=== Duplicates: ./-dash" "$dup_dash"
(cd "$REL" && run_audit duplicates -dash) >/dev/null 2>&1
expect_eq "duplicates relative -dash exits 0" 0 "$?"

dup_01="$(run_audit duplicates "$DUP" 01 --json)"
json_valid_nulls "duplicates min_mb 01 JSON valid" "$dup_01"
expect_eq "duplicates min_mb 01 normalized to 1" 1 "$(json_plist "$dup_01" | plutil -extract minSizeMB raw -o - - 2>/dev/null)"

DOD="$FIX_HOME/dupodd"
mkdir -p "$DOD"
head -c 1100000 /dev/zero | tr '\0' 'H' > "$DOD/odd"$'\n'"name.bin"
head -c 1100000 /dev/zero | tr '\0' 'H' > "$DOD/odd"$'\t'"name.bin"
head -c 1100000 /dev/zero | tr '\0' 'M' > "$DOD/normal.bin"
cp "$DOD/normal.bin" "$DOD/normal copy.bin"
dod_json="$(run_audit duplicates "$DOD" 1 --json)"
json_valid "duplicates odd names JSON valid" "$dod_json"
expect_eq "duplicates odd names skippedNames 2" 2 "$(printf '%s\n' "$dod_json" | plutil -extract skippedNames raw -o - - 2>/dev/null)"
expect_not_contains "duplicates odd names not listed" "name.bin" "$dod_json"
expect_contains "duplicates normal pair found beside odd names" "normal copy.bin" "$dod_json"

DCAP="$FIX_HOME/dupcap"
mkdir -p "$DCAP"
head -c 3000000 /dev/zero | tr '\0' 'I' > "$DCAP/rep.txt"
head -c 2000000 /dev/zero | tr '\0' 'J' > "$DCAP/rep copy.txt"
head -c 1100000 /dev/zero | tr '\0' 'K' > "$DCAP/rep (2).txt"
cap_json="$(run_audit duplicates "$DCAP" 1 2 --json)"
json_valid_nulls "duplicates max_files 2 JSON valid" "$cap_json"
expect_eq "duplicates max_files 2 sets fileCapReached" true "$(json_plist "$cap_json" | plutil -extract fileCapReached raw -o - - 2>/dev/null)"
expect_eq "duplicates max_files 2 scans two files" 2 "$(json_plist "$cap_json" | plutil -extract scannedFiles raw -o - - 2>/dev/null)"
expect_contains "duplicates max_files 2 keeps second largest file" "rep copy.txt" "$cap_json"
expect_not_contains "duplicates max_files 2 drops smallest file" "rep (2).txt" "$cap_json"
cap_default="$(run_audit duplicates "$DCAP" 1 --json)"
expect_eq "duplicates default run fileCapReached false" false "$(json_plist "$cap_default" | plutil -extract fileCapReached raw -o - - 2>/dev/null)"
run_audit duplicates "$DCAP" 1 0 >/dev/null 2>&1
expect_eq "duplicates max_files 0 exits 1" 1 "$?"
run_audit duplicates "$DCAP" 1 abc >/dev/null 2>&1
expect_eq "duplicates max_files abc exits 1" 1 "$?"

DORD="$FIX_HOME/duporder"
mkdir -p "$DORD"
head -c 1100000 /dev/zero | tr '\0' 'P' > "$DORD/small_a.bin"
cp "$DORD/small_a.bin" "$DORD/small_b.bin"
head -c 3000000 /dev/zero | tr '\0' 'Q' > "$DORD/big_a.bin"
cp "$DORD/big_a.bin" "$DORD/big_b.bin"
ord_text="$(run_audit duplicates "$DORD" 1)"
first_hash_line="$(printf '%s\n' "$ord_text" | grep '^  Hash ' | sed -n 1p)"
expect_contains "duplicates larger group printed first" "(3000000 bytes)" "$first_hash_line"

DTR="$FIX_HOME/duptrunc"
mkdir -p "$DTR"
i=1
while [ "$i" -le 30 ]; do
  { head -c 1100000 /dev/zero | tr '\0' 'X'; printf '%s' "$i"; } > "$DTR/Zqx doc ($i).txt"
  i=$((i + 1))
done
tr_json="$(run_audit duplicates "$DTR" 1 --json)"
json_valid_nulls "duplicates truncated JSON valid" "$tr_json"
expect_eq "duplicates 30 same-stem files set similarPairsTruncated" true "$(json_plist "$tr_json" | plutil -extract similarPairsTruncated raw -o - - 2>/dev/null)"
tr_text="$(run_audit duplicates "$DTR" 1)"
expect_contains "duplicates truncated text prints Note" "Note: similar-name pair list truncated" "$tr_text"

cap_text="$(run_audit duplicates "$DCAP" 1 2)"
expect_contains "duplicates cap text prints Note" "Note: file cap reached" "$cap_text"
odd_text="$(run_audit duplicates "$DOD" 1)"
expect_contains "duplicates skipped names text prints Note" "Note: 2 file(s) skipped" "$odd_text"
expect_not_contains "duplicates clean folder prints no Note" "Note:" "$dup_text"

DPDF="$FIX_HOME/dupdoc"
mkdir -p "$DPDF"
head -c 1100000 /dev/zero | tr '\0' 'R' > "$DPDF/Zqx paper.pdf"
head -c 1100000 /dev/zero | tr '\0' 'S' > "$DPDF/Zqx paper copy.pdf"
pdf_json="$(env HOME="$FIX_HOME" PATH="$STUB_DIR:$PATH" /bin/bash "$AUDIT" duplicates "$DPDF" 1 --json)"
json_valid "duplicates pdf pair JSON valid with stub mdls" "$pdf_json"
expect_eq "duplicates pagesA 7 for pdf pair" 7 "$(printf '%s\n' "$pdf_json" | plutil -extract similarNamePairs.0.pagesA raw -o - - 2>/dev/null)"

DBIN="$FIX_HOME/dupbin"
mkdir -p "$DBIN"
head -c 1100000 /dev/zero | tr '\0' 'T' > "$DBIN/Zqx data.bin"
head -c 1100000 /dev/zero | tr '\0' 'U' > "$DBIN/Zqx data copy.bin"
bin_json="$(env HOME="$FIX_HOME" PATH="$STUB_DIR:$PATH" /bin/bash "$AUDIT" duplicates "$DBIN" 1 --json)"
json_valid_nulls "duplicates bin pair JSON valid with stub mdls" "$bin_json"
expect_contains "duplicates pagesB null for bin pair" '"pagesB":null' "$bin_json"

# skipped counts: unreadable folders (chmod 000 is restored right after each case)
expect_at_least() { # name minimum actual
  if [ "$3" -ge "$2" ] 2>/dev/null; then pass "$1"; else fail "$1" "expected at least [$2] got [$3]"; fi
}

prio_json="$(run_audit measure --json)"
json_valid "measure priority JSON valid" "$prio_json"
expect_eq "measure priority mode skippedCount 0" 0 "$(printf '%s\n' "$prio_json" | plutil -extract skippedCount raw -o - - 2>/dev/null)"
expect_not_contains "measure priority mode prints no Note" "Note:" "$priority_text"

meas_clean_json="$(run_audit measure "$MEAS" 15 --json)"
expect_eq "measure clean folder skippedCount 0" 0 "$(printf '%s\n' "$meas_clean_json" | plutil -extract skippedCount raw -o - - 2>/dev/null)"
expect_not_contains "measure clean folder prints no Note" "Note:" "$(run_audit measure "$MEAS" 15)"
expect_eq "duplicates clean folder skippedCount 0" 0 "$(json_plist "$dup_01" | plutil -extract skippedCount raw -o - - 2>/dev/null)"

UNR="$FIX_HOME/unreadable"
mkdir -p "$UNR/open" "$UNR/locked"
head -c 1100000 /dev/zero | tr '\0' 'V' > "$UNR/open/same1.bin"
cp "$UNR/open/same1.bin" "$UNR/open/same2.bin"
head -c 1100000 /dev/zero | tr '\0' 'W' > "$UNR/locked/hidden.bin"

UT="$FIX_HOME/unreadable-target"
mkdir -p "$UT"
head -c 100000 /dev/zero > "$UT/inside.bin"

if [ "$(id -u)" -eq 0 ]; then
  skip "measure unreadable subfolder" "running as root, chmod 000 does not block reads"
  skip "measure unreadable target folder" "running as root, chmod 000 does not block reads"
  skip "duplicates unreadable subfolder" "running as root, chmod 000 does not block reads"
else
  chmod 000 "$UNR/locked"
  unr_meas_json="$(run_audit measure "$UNR" 15 --json)"
  unr_meas_text="$(run_audit measure "$UNR" 15)"
  chmod 755 "$UNR/locked"
  json_valid "measure unreadable subfolder JSON valid" "$unr_meas_json"
  expect_at_least "measure unreadable subfolder skippedCount 1 or more" 1 "$(printf '%s\n' "$unr_meas_json" | plutil -extract skippedCount raw -o - - 2>/dev/null)"
  expect_contains "measure unreadable subfolder still lists readable item" "$UNR/open" "$unr_meas_text"
  expect_contains "measure unreadable subfolder prints Note" "items could not be read" "$unr_meas_text"
  expect_not_contains "measure unreadable subfolder lists no du error line" "du: " "$unr_meas_text"
  expect_not_contains "measure unreadable subfolder JSON has no du error item" '"path":"du:' "$unr_meas_json"

  chmod 000 "$UT"
  ut_json="$(run_audit measure "$UT" 15 --json)"
  chmod 755 "$UT"
  json_valid "measure unreadable target JSON valid" "$ut_json"
  expect_at_least "measure unreadable target skippedCount 1 or more" 1 "$(printf '%s\n' "$ut_json" | plutil -extract skippedCount raw -o - - 2>/dev/null)"

  chmod 000 "$UNR/locked"
  unr_dup_json="$(run_audit duplicates "$UNR" 1 --json)"
  unr_dup_text="$(run_audit duplicates "$UNR" 1)"
  chmod 755 "$UNR/locked"
  json_valid_nulls "duplicates unreadable subfolder JSON valid" "$unr_dup_json"
  expect_at_least "duplicates unreadable subfolder skippedCount 1 or more" 1 "$(json_plist "$unr_dup_json" | plutil -extract skippedCount raw -o - - 2>/dev/null)"
  expect_contains "duplicates unreadable subfolder still lists readable match" "$UNR/open/same2.bin" "$unr_dup_text"
  expect_contains "duplicates unreadable subfolder prints Note" "items could not be read" "$unr_dup_text"
fi

# privacy-blocked folder: find fails with "Operation not permitted" although [ -r ] passes (stubbed find, runs as root too)
BLK_STUBS="$TMP_ROOT/blocked-stubs"
PRV="$FIX_HOME/privacy"
mkdir -p "$BLK_STUBS" "$PRV"
head -c 100000 /dev/zero > "$PRV/inside.bin"
cat > "$BLK_STUBS/find" <<'STUB'
#!/bin/bash
echo "find: blocked: Operation not permitted" >&2
exit 1
STUB
chmod 755 "$BLK_STUBS/find"
prv_json="$(env HOME="$FIX_HOME" PATH="$BLK_STUBS:$PATH" /bin/bash "$AUDIT" measure "$PRV" 5 --json)"
prv_text="$(env HOME="$FIX_HOME" PATH="$BLK_STUBS:$PATH" /bin/bash "$AUDIT" measure "$PRV" 5)"
json_valid "measure privacy-blocked folder JSON valid" "$prv_json"
expect_eq "measure privacy-blocked folder skippedCount 1" 1 "$(printf '%s\n' "$prv_json" | plutil -extract skippedCount raw -o - - 2>/dev/null)"
expect_contains "measure privacy-blocked folder prints Note" "items could not be read" "$prv_text"

# usage
run_audit >/dev/null 2>&1
expect_eq "no arguments exits 1" 1 "$?"
run_audit bogus-action >/dev/null 2>&1
expect_eq "unknown action exits 1" 1 "$?"

# read-only proof: every fixture file keeps path, size, mtime, mode and MD5
snapshot_fixtures() {
  find "$FIX_HOME" -type f 2>/dev/null | sort | while IFS= read -r f; do
    printf '%s|%s|%s\n' "$f" "$(stat -f '%z %m %Sp' "$f" 2>/dev/null)" "$(md5 -q "$f" 2>/dev/null)"
  done
}

snap_before="$(snapshot_fixtures)"
run_audit baseline >/dev/null 2>&1
run_audit measure "$MEAS" 15 >/dev/null 2>&1
ca_reset
CA_HOME="$FIX_HOME"
ca_run --json Zqxghost com.zqx.fake >/dev/null 2>&1
run_audit duplicates "$DUP" 1 >/dev/null 2>&1
snap_after="$(snapshot_fixtures)"
expect_eq "read-only: fixture listing unchanged after all actions" "$snap_before" "$snap_after"

printf 'Summary: %s passed, %s failed, %s skipped\n' "$PASS_COUNT" "$FAIL_COUNT" "$SKIP_COUNT"
if [ "$FAIL_COUNT" -gt 0 ]; then
  exit 1
fi
exit 0
