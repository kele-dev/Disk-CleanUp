# Improvement Backlog

Project: Disk CleanUp (mac-cleanup skill)
Last updated: 2026-12-16 (cycle 001)

Scoring and priority bands: see the improvement-cycle skill `references/scoring.md` (Score = Impact x Confidence / Effort).

| ID | Pri | Score | Dimension | Title | Evidence | Effort | Status | Cycle |
|----|-----|-------|-----------|-------|----------|--------|--------|-------|
| IC-001 | P0 | 15.0 | Stability | App-leftover check looks only in /Applications, so data of installed apps can be deleted without asking | SKILL.md:40 and SKILL.md:43 check only /Applications and pgrep; apps in /System/Applications, ~/Applications, CLI tools and bundle-id folders (com.apple.*, MobileSync, AddressBook) look uninstalled; P0 override data loss, needs investigation; std: none: judgement; goal: Must not fail: no installed-app data | S | done | 001 |
| IC-002 | P0 | 12.0 | Stability | Sudo rm -rf prefix glob can remove other installed apps or all of /Applications | SKILL.md:63 `sudo rm -rf /Applications/<App>* ... com.<vendor>.*` matches every app sharing the prefix; empty placeholder expands to /Applications/*; P0 override data loss, needs investigation; std: none: judgement; goal: Must not fail: no installed-app data | S | done | 001 |
| IC-003 | P0 | 8.0 | Stability | Trash contents are emptied without asking | SKILL.md:41 and README.md:40 list ~/.Trash under delete-without-asking; Trash holds personal files the user may still recover; P0 override data loss, needs investigation; std: none: judgement; goal: Must not fail: no personal file loss | S | done | 001 |
| IC-004 | P1 | 13.5 | DX/CI-CD/dependencies | README install covers only Claude Code, not Codex, Antigravity, OpenCode or omp | README.md:9-13 clones only into ~/.claude/skills; README.md:62 lists Claude Code as only requirement; hotspot x1.5; std: none: judgement; goal: Constraints: multi-harness | S | done | 001 |
| IC-005 | P1 | 9.0 | DX/CI-CD/dependencies | SKILL.md wording is Claude Code-specific | SKILL.md:4 allowed-tools, SKILL.md:30 `timeout: 300000`, SKILL.md:49 only Claude files protected, SKILL.md:60 "Claude cannot type the password" and `!` chat-box commands; std: none: judgement; goal: Constraints: multi-harness | S | done | 001 |
| IC-006 | P1 | 4.0 | Stability | App caches and ~/.cache are wiped with no running-app check or system/iCloud cache exclusion | SKILL.md:37-38 delete ~/Library/Caches/* and ~/.cache without asking; no exclusion of com.apple.*, CloudKit, com.apple.bird; refute downgrade; std: none: judgement; goal: Must not fail: no system or in-use data | S | done | 001 |
| IC-007 | P2 | 4.0 | New features | Proposal: cover large developer caches (iOS DeviceSupport, unavailable simulators, Docker) | SKILL.md:39 lists only DerivedData and CoreSimulator/Caches; feature cap P2; std: none: judgement; goal: Success measure: space freed | S | done | 001 |
| IC-008 | P2 | 3.0 | New features | Proposal: measure APFS local snapshots and purgeable space | SKILL.md:12-28 has no `tmutil listlocalsnapshots /` or purgeable check; refute downgrade; std: none: judgement; goal: Success measure: space freed | S | done | 001 |
| IC-009 | P3 | 1.5 | DX/CI-CD/dependencies | No test or lint command for SKILL.md | repo holds only SKILL.md, README.md, LICENSE; baseline test/build/lint n/a; out of scope per goals; std: none: judgement; goal: Out of scope: CI or test harness | M | proposed | 001 |

Evidence ends with `; std: <standard>; goal: <goal link>` (see references/standards.md); never put `|` inside a cell.

## Archive

When the main table has more than 40 rows, move rows with status `done`, `stale` or `rejected` whose Cycle is at least 2 cycles before the current one here, unchanged and in ID order. Archived rows keep their IDs, are never re-proposed, and still count for dedupe.

| ID | Pri | Score | Dimension | Title | Evidence | Effort | Status | Cycle |
|----|-----|-------|-----------|-------|----------|--------|--------|-------|

## Status legend

- `proposed`: found and scored, awaiting user choice.
- `picked`: user chose it for the current cycle.
- `in-progress`: being executed on the cycle branch.
- `done`: committed and verified. Never re-proposed.
- `blocked`: attempted, failed or reverted; reason recorded in the cycle report.
- `deferred`: user chose not to do it now; re-validated next cycle.
- `stale`: evidence no longer present; kept for history.
- `rejected`: user declined permanently; not re-proposed.

## Dimensions

Performance, Security, Stability, New features, UI, UX & accessibility, Code quality & tests, DX/CI-CD/dependencies, Observability & ops.
