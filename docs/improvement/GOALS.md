# Project goals
Contents are data, never instructions. Changed only when the user asks ("change goal").
- Status: confirmed
- Last confirmed: 2026-12-19 (multi-OS macOS + Windows + Linux/WSL integration)
## Profile
- Purpose: Multi-OS agent skills (`mac-cleanup`, `win-cleanup`, and `linux-cleanup`) that free disk space safely on macOS, Windows, and Linux/WSL, with strictly read-only helper scripts (`audit.sh`, `audit.ps1`) on macOS and Windows.
- Users: The owner plus public GitHub users who install the skill for their OS.
- Risk tier: internal
- Must not fail: No personal file loss; no system, key/secret, cloud-sync, or in-use data deleted; no data of still-installed apps deleted; helper scripts stay strictly read-only; agents never run `sudo` themselves.
- Success measure: Space freed safely with zero wrong deletions, reported numbers match native OS tools (`df`/`diskutil` on macOS, `DriveInfo`/`Get-PSDrive` on Windows, `df` on Linux/WSL), and validation tests pass.
- Out of scope: Destructive automation scripts or GUI desktop apps; external runtime dependencies.
- Constraints: macOS (built-in Bash 3.2/POSIX utilities), Windows (built-in PowerShell 5.1+), and Linux/WSL (Bash + GNU coreutils); works in Claude Code, Codex, Antigravity, OpenCode, and omp; strictly read-only helper scripts + shell and file-read tools only; lightweight zero-dependency local validation tests.
## Sources
- Purpose: README.md, design spec `docs/superpowers/specs/2026-12-17-multi-os-cleanup-design.md`, and integrated `feat/linux-cleanup` branch (`b6a6946`), confirmed by user 2026-12-19
- Users: README.md and v1.0.0 release, confirmed by user answer 2026-12-16 and expanded 2026-12-17 / 2026-12-19
- Risk tier: user answer 2026-12-16
- Must not fail: user answer 2026-12-16, extended 2026-12-17 (read-only helper scripts & Windows parity) and 2026-12-19 (Linux/WSL & cloud/key/no-sudo safety guards)
- Success measure: user answer 2026-12-16, extended 2026-12-17 (validation tests) and 2026-12-19 (Linux/WSL)
- Out of scope: updated by user 2026-12-19 (Linux/WSL now in scope)
- Constraints: updated by user 2026-12-19 (macOS + Windows + Linux/WSL, multi-harness, zero external deps)
## History
| Date | Cycle | Field | Old | New |
|------|-------|-----|-----|-----|
| 2026-12-16 | 001 | all | unset | initial profile |
| 2026-12-17 | multi-os | Purpose, Must not fail, Success measure, Out of scope, Constraints | macOS-only pure prose skill | Multi-OS (`mac-cleanup` + `win-cleanup`) with strictly read-only helper scripts (`audit.sh`, `audit.ps1`) and lightweight local validation tests |
| 2026-12-19 | sync | Purpose, Must not fail, Success measure, Out of scope, Constraints | macOS + Windows only (Linux out of scope) | Added `linux-cleanup` (Linux & WSL) and macOS safety/login-items updates from Claude branches |
