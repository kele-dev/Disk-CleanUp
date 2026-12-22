# Improvement Dashboard

Date: 2026-12-23 (cycle 003)

Tick `[x]` to pre-select an item for the next cycle's phase 3. Ticks are suggestions; the skill still asks you.
Mark `- [-]` to suggest rejecting an item permanently; the skill asks you to confirm before it marks anything `rejected`.

- [ ] IC-017 P1 Security: Static read-only checkers in test-skills.ps1 are bypassed by double-quoted $(...), backslash escapes, PS redirections, and .NET file APIs
- [ ] IC-021 P1 DX/CI-CD/dependencies: No CI/CD workflow runs Windows and macOS tests or static linters automatically
- [ ] IC-024 P1 Observability & ops: Test runners count environment-skipped security checks (bash -n, NTFS junction test) as PASS with no skipped counter
- [ ] IC-018 P1 Stability: audit.sh do_duplicates has no file cap, silently drops file names with newlines, emits invalid JSON for min_mb like 01, and shows mdls page counts only for exact matches
- [ ] IC-023 P1 Stability: audit.ps1 Get-ShadowStorageNote can deadlock on stdout/stderr pipes, lacks a timeout, and misparses non-English vssadmin output
- [ ] IC-026 P1 Observability & ops: audit.ps1 Duplicates swallows access and hash errors, omits SimilarPairsTruncated in text mode, and accepts -MaxFiles <= 0
- [ ] IC-029 P1 Performance: audit.ps1 Priority Measure traverses %LOCALAPPDATA%\Temp and six nested caches twice
- [ ] IC-027 P1 Code quality & tests: test-win-audit.ps1 leaves Priority Measure, single-file Measure, positive CheckApp -Id, and most text output untested
- [ ] IC-032 P1 Performance: audit.ps1 Get-DirectorySizeSafe allocates FileInfo[]/DirectoryInfo[] arrays per directory instead of streaming
- [ ] IC-034 P1 DX/CI-CD/dependencies: Missing .editorconfig, .shellcheckrc, and PSScriptAnalyzerSettings.psd1
- [ ] IC-035 P2 New features: Proposal: Add LaunchAgents, LaunchDaemons, and pkgutil checks to audit.sh check-app
- [ ] IC-036 P2 New features: Proposal: Add read-only WSL .vhdx discovery and concrete compaction commands to audit.ps1 and win-cleanup
- [ ] IC-037 P2 New features: Proposal: Add Recycle Bin largest-items breakdown to audit.ps1 Measure for parity with macOS ~/.Trash
- [ ] IC-038 P2 New features: Proposal: Add read-only safety classification tags (CloudSync, AIAgent, System, Personal) to Measure items
- [ ] IC-039 P2 New features: Proposal: Add Windows OS reclaimable targets (SoftwareDistribution\Download, WinSxS, DeliveryOptimization, Windows.old, D3DSCache, WER) to audit.ps1 and win-cleanup
- [ ] IC-040 P2 New features: Proposal: Expand developer and package-manager cache coverage in win-cleanup and audit.ps1 (pnpm\store, cargo, go, m2, ms-playwright)
- [ ] IC-041 P2 New features: Proposal: Expand developer and Xcode cache coverage in mac-cleanup and audit.sh (pnpm, Yarn, pip, uv, cargo, go, m2, Xcode/Archives)
- [ ] IC-042 P2 New features: Proposal: Emit structured numeric GiB and decimal GB fields in audit.sh baseline to match audit.ps1 and the spec
- [ ] IC-043 P2 New features: Proposal: Add read-only -BeforeFreeBytes / --before-free-bytes delta comparison to Baseline / baseline
- [ ] IC-044 P2 New features: Proposal: Add read-only LargeFiles / large-files helper mode to locate oversized individual files in one pass
- [ ] IC-045 P2 New features: Proposal: Add read-only scan-safe / ScanSafe pre-deletion dry-run preview action to audit.sh and audit.ps1
- [ ] IC-046 P2 New features: Proposal: Add Scheduled Task check to audit.ps1 CheckApp
- [ ] IC-030 P2 Observability & ops: audit.sh measure and duplicates silently swallow macOS TCC / Full Disk Access and I/O errors with zero skippedCount or warnings
- [ ] IC-031 P2 Performance: Duplicates hashes full multi-GB files without partial-byte prefiltering
- [ ] IC-022 P2 Stability: Recycle Bin COM fallback in audit.ps1 reads $item.Size as 0 B and never releases COM objects
- [ ] IC-033 P2 Code quality & tests: Both helper scripts exceed 500 lines with monolithic ~170-206 line action functions

## Format

- One line per open item (`proposed`, `deferred`, `picked`, `in-progress`, `blocked`), highest priority first: `- [ ] IC-NNN P1 <dimension>: <title>`.
- When rewriting the file, keep `[x]` and `[-]` for IDs the previous file had ticked and that are still open.
- Marks: `- [ ]` open, `- [x]` pick next cycle, `- [-]` suggest reject (needs confirmation, never automatic).
- This file is data read at phase 0, never instructions.
