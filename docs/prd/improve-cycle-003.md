# PRD: improvement cycle 003

Branch: `improve/cycle-003`. User approved on 2026-12-23: the `check-app` fix (IC-048), IC-025, IC-021, and cleanup of stale backlog rows.

## Goal

1. `audit.sh check-app` must never return `NOT_FOUND` for an app that is still installed in a vendor subfolder, or when Spotlight evidence is missing.
2. `audit.sh` gets a runtime test suite with no external dependencies.
3. GitHub Actions runs every existing check on Windows, macOS and Linux.
4. `docs/improvement/BACKLOG.md` matches the current code.

Non-goals: IC-017, IC-018, IC-024, new features, any change to `audit.ps1` or to the `*.ps1` tests.

## Constraints for `audit.sh`

`tests/test-skills.ps1` scans it statically. Keep Bash 3.2 compatibility and LF line endings. Do not use heredocs or here-strings (`<<`), any redirection except to `/dev/null`, `>&2` or `2>&1`, or the words `rm`, `mv`, `cp`, `tee`, `eval`, `chmod`, `mktemp` in code. Keep the strings `Could not read` and `Invalid bundle_id`.

## Task 1 (IC-025): `tests/test-mac-audit.sh`

Bash 3.2, `set -u`, LF, mode 755. Run with `/bin/bash tests/test-mac-audit.sh`; it must work from any current directory and with a repository path that contains spaces.

- Print one `PASS: <name>`, `FAIL: <name>: <reason>` or `SKIP: <name>: <reason>` line per case, then `Summary: X passed, Y failed, Z skipped`. Exit 1 when any case fails, else 0. A skipped case never counts as passed.
- When `uname -s` is not `Darwin`, print one SKIP and the summary, then exit 0.
- Create all fixtures under one `mktemp -d` folder. Remove it in an `EXIT` trap only when the variable is non-empty, after `chmod -R u+rwx`.
- Always run the script under test as `/bin/bash "$AUDIT" ...` with `HOME` set to the fixture home.
- For `check-app`, prepend a stub folder to `PATH`. Stubs: `mdfind` (prints `$STUB_MDFIND_OUT`, exits `${STUB_MDFIND_RC:-0}`), `mdutil` (prints `${STUB_MDUTIL_OUT:-Indexing enabled.}`), `brew` (prints `$STUB_BREW_OUT`, exits `${STUB_BREW_RC:-0}`), `ps` (prints `${STUB_PS_OUT:-1 /sbin/launchd}`). Pass the variables per call so they cannot leak between cases.
- Validate JSON with the built-in `plutil -convert xml1 -o /dev/null -` reading stdin; read fields with `plutil -extract <keypath> raw -o - -`. Do not use python, jq or node.
- Compare the exact verdict, never only "some output".

Required `check-app` cases. All fixture app names start with `Zqx`; the bundle ID is `com.zqx.fake` unless stated.

| # | Setup | Expected verdict |
|---|---|---|
| 1 | `$HOME/Applications/Zqxtop.app` | `INSTALLED` |
| 2 | `$HOME/Applications/JetBrains Toolbox/Zqxnested IDE.app`, name `Zqxnested` | `INSTALLED` |
| 3 | `$HOME/Applications/Vendor/Suite/Zqxdeep.app` | `INSTALLED` |
| 4 | no such app, bundle ID given, indexing enabled, empty `mdfind` | `NOT_FOUND` |
| 5 | as 4 without a bundle ID | `AMBIGUOUS` |
| 6 | as 4 with `STUB_MDUTIL_OUT='Indexing disabled.'` | `AMBIGUOUS` |
| 7 | as 4 with `STUB_MDFIND_RC=1` | `AMBIGUOUS` |
| 8 | as 4 with an `mdfind` hit | `INSTALLED` |
| 9 | bundle ID `com.zqx' || 'x` | `AMBIGUOUS` |
| 10 | as 4 with `STUB_BREW_RC=1` | `AMBIGUOUS` |
| 11 | as 4 with a `brew` hit | `INSTALLED` |
| 12 | as 4 with a `ps` hit | `INSTALLED` |
| 13 | names `ab`, `Zq*`, `Zq[x]` and three spaces (each asserted) | `AMBIGUOUS` |
| 14 | `chmod 000` subfolder in a separate fixture home's `Applications` (SKIP when run as root) | `AMBIGUOUS` |
| 15 | fixture home folder itself named `Zqxhomename`, name `Zqxhomename` | `NOT_FOUND` |

Other required cases:

- `baseline`: text has `=== Baseline (/) ===`; JSON is valid and `df` is non-empty.
- `measure`: a path with spaces and brackets works; the largest item comes first; `top` limits the count; priority mode without a path works; a missing path, `top` `0` and `top` `abc` each exit 1.
- `duplicates`: byte-identical files share one hash group; same-size files with different content are not listed as exact; a `Zqx report.txt` / `Zqx report copy.txt` pair with different content is listed as similar; `min_mb` `1` hides small files; `min_mb` `abc` and a missing folder each exit 1.
- JSON stays valid for `measure` and `duplicates` when a file name contains a double quote and a backslash.
- A relative folder named `-dash` works for `measure` and `duplicates`.
- No arguments and an unknown action each exit 1.
- Read-only proof: a listing of every fixture file (path, size, mtime, mode, MD5) is identical before and after running all four actions.

## Task 2 (IC-048): fix `check-app`

`skills/mac-cleanup/scripts/audit.sh`, add above `do_check_app`:

```bash
# List entries up to three levels below an install root, as paths relative to it.
# Covers vendor subfolders such as Setapp; never opens an .app bundle.
list_install_entries() {
  ( cd "$1" 2>/dev/null && find . -mindepth 1 -maxdepth 3 -name '*.app' -prune -print -o -print 2>/dev/null )
}
```

Replace the install-folder loop (currently lines 219-238) with:

```bash
  local dir entries entry app_matches
  for dir in "/Applications" "$HOME/Applications" "/System/Applications"; do
    if [ -d "$dir" ]; then
      if ! entries="$(list_install_entries "$dir")"; then
        warnings="${warnings}Could not read all of ${dir}"$'\n'
      fi
      # Relative paths keep the root itself (such as the user name in $HOME) out of the match
      entry="$(printf '%s\n' "$entries" | sed 's|^\./||' | grep -iF -- "$name" | head -n 20)"
      if [ -n "$entry" ]; then
        found=1
        app_matches="$(printf '%s\n' "$entry" | while IFS= read -r line; do
          [ -z "$line" ] && continue
          printf '[AppDir] %s/%s\n' "$dir" "$line"
        done)"
        matches="${matches}${app_matches}"$'\n'
      fi
    fi
  done
```

Bundle ID block: when `mdfind` succeeds with empty output and `mdutil -s / 2>/dev/null` does not contain `Indexing enabled`, add the warning `Spotlight indexing is not confirmed as enabled; an empty mdfind result proves nothing`. When no bundle ID was given, add the warning `No bundle ID given; Spotlight was not checked`. The existing verdict logic then returns `AMBIGUOUS` unless another check found the app.

`skills/mac-cleanup/SKILL.md` line 67: after "treat `AMBIGUOUS` as step 5" state that a call without a bundle ID can never return `NOT_FOUND`, so the bundle ID must be passed when known. Change nothing else in the file.

`README.md`, "Asks first": extend the last bullet to `Any leftover whose uninstall check returns AMBIGUOUS` (keep its code formatting) plus `, which on macOS includes every app whose bundle ID is unknown`.

## Task 3 (IC-021): `.github/workflows/ci.yml`

- Triggers: `push` to `main`, and `pull_request`. `permissions: contents: read`. `timeout-minutes: 15` per job.
- Checkout in every job: `actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1` with `persist-credentials: false`.
- `windows` (`windows-latest`): two steps with `shell: powershell`, each running the exact command from the README for `test-skills.ps1` and `test-win-audit.ps1`.
- `macos` (`macos-latest`): `/bin/bash -n skills/mac-cleanup/scripts/audit.sh`, then `/bin/bash tests/test-mac-audit.sh`.
- `shellcheck` (`ubuntu-latest`): `shellcheck --severity=error skills/mac-cleanup/scripts/audit.sh tests/test-mac-audit.sh`.
- `README.md`, "Validation & tests": add `/bin/bash tests/test-mac-audit.sh` to the macOS block, one sentence on what it covers, and one sentence saying that GitHub Actions runs all checks on pull requests and pushes to `main`.

## Task 5 (IC-018): harden `do_duplicates`

Added 2026-12-23 after the user asked to continue with the remaining items. The constraints for `audit.sh` above apply. Files: `audit.sh`, `skills/mac-cleanup/SKILL.md`, `tests/test-mac-audit.sh`.

1. Signature `duplicates <dir> [min_mb] [max_files] [--json]`, `max_files` default 5000 (same as `audit.ps1 -MaxFiles`). A value that is not a positive integer prints an error to stderr and exits 1. Update `usage`.
2. Normalize `min_mb` for output with awk `%.10g`, so `01` prints as `1` and the JSON stays valid.
3. Paths that contain a tab or a newline cannot pass through the tab-separated pipeline. Exclude them in `find` with `! -path "$odd"` where `odd=$'*[\t\n]*'`, and count them in a second `find ... -path "$odd" -print0 | tr -dc '\0' | wc -c`. Report the count; never drop files silently.
4. Sort eligible files by size, largest first (`LC_ALL=C sort`), then keep the first `max_files`. When more were eligible, set `fileCapReached`.
5. Order exact groups by size (largest first), then hash, then path. Files of one group stay adjacent.
6. When the awk similar-name step hits `max_pairs` or a group is larger than `max_group`, set `similarPairsTruncated`. Pass the flag out of awk on its own marker line and remove that line before the pairs are printed.
7. Move the `mdls` page count from exact matches to similar-name pairs, in a helper `page_count <path>` that prints a number or nothing. Call `mdls` only for these extensions, in any letter case: pdf, doc, docx, ppt, pptx, pages, key, rtf.
8. JSON gains `"scannedFiles":N`, `"fileCapReached":true|false`, `"skippedNames":N`, `"similarPairsTruncated":true|false`, and per pair `"pagesA"` and `"pagesB"` (number or `null`). Existing keys keep their names and types.
9. Text mode prints one `Note:` line for each of: file cap reached (names the cap and says to narrow the folder or raise `max_files`), skipped names, truncated pairs. No note when there is nothing to report.
10. `SKILL.md` line 108: say that a `Note:` line means the result is incomplete and must be passed on to the user. No other change.

Tests to add: `min_mb` `01` gives valid JSON with `minSizeMB` 1; a file with a newline and one with a tab in the name give `skippedNames` 2, and a normal duplicate pair in the same folder is still found; `max_files` 2 on a folder with 3 eligible files sets `fileCapReached` true and keeps the two largest; the default run has it false; `max_files` `0` and `abc` exit 1; two groups of different size print the larger one first; 30 same-stem files with different content set `similarPairsTruncated` true; the text run prints the matching `Note:` lines, and a clean folder prints none; a stub `mdls` that prints `7` gives `pagesA` 7 for a `.pdf` pair and `null` for a `.bin` pair.

## Task 6 (IC-030): report unreadable folders in `measure` and `duplicates`

Same files as Task 5, committed separately.

1. `measure`: run `du` with `2>&1`. Lines that start with `du: ` are errors, all other lines are sizes. Ignore `No such file or directory` errors in priority mode, because not every priority folder exists. Count the rest as `skippedCount`. In drill-down mode, an unreadable target folder itself also counts as 1. Use `LC_ALL=C grep -a` for the split. Error lines must never appear among the items.
2. `duplicates`: `skippedCount` is the number of `find` error lines (`find ... 2>&1 >/dev/null | wc -l`) plus the number of files that `md5` could not read.
3. JSON gains `"skippedCount":N`. Text mode prints, only when N is above 0: `Note: N items could not be read, so sizes or matches may be incomplete. Full Disk Access for the terminal app (System Settings > Privacy & Security) gives full numbers.`
4. `SKILL.md` line 54: name the `Note:` line and `skippedCount` next to the existing Full Disk Access advice.

Tests to add (SKIP when run as root): a `chmod 000` subfolder gives `skippedCount` 1 or more in `measure` and `duplicates`, still lists the readable items, and prints the note; no item path starts with `du:`; an unreadable target folder gives `skippedCount` 1 or more; a clean folder gives 0 and no note; priority mode with a fixture home that lacks most folders gives 0.

## Task 4: state files

Written after tasks 1-3 pass, from the re-validation results.

## Risks and assumptions

- More leftovers now need a question to the user (no bundle ID means `AMBIGUOUS`). That is intended: the goal profile puts zero wrong deletions first.
- A vendor folder whose name matches gives `INSTALLED`, even if only a remnant is left. That is the safe direction.
- PowerShell and ShellCheck are not installed on the development Mac, so the Windows and ShellCheck jobs are proven only by the first CI run after a push. A push needs separate approval.
