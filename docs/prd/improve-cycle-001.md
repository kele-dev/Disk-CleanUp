# PRD: improvement cycle 001 for mac-cleanup

## Goal
Fix backlog items IC-001..IC-008 in `SKILL.md` and `README.md` so the skill never deletes data of installed apps, personal files or in-use data, works in Claude Code, Codex, Antigravity, OpenCode and omp, and finds more reclaimable space. One commit per item on branch `improve/cycle-001`.

## Non-goals
No scripts, CI or tests (out of scope per `docs/improvement/GOALS.md`). No other OS. No restructuring beyond the text named. Do not touch `docs/`, `LICENSE`, or the frontmatter `name`/`description`.

## Conventions
- Keep existing style: numbered `##` sections, `-` bullets, backticked paths, short sentences.
- Locate edits by the OLD text quoted below (line numbers shift); each OLD text exists exactly once.
- Commit message: `improve(<dimension>): <title>`.
- Each task: edit only its files, run its verify command exactly as written in its code block, then commit only those files.

## Tasks (execute in order T1..T8)

### T1 IC-001 (stability) Prove an app is uninstalled before deleting leftovers. Files: SKILL.md, README.md
- SKILL.md OLD: `- Leftovers of an app that is no longer in `/Applications`: its folders in `~/Library/Application Support`, `~/Library/Caches`, `~/Library/Containers`, `~/Library/Group Containers` (for example `*.com.adobe.*`), `~/Library/Preferences/<bundle-id>.plist`.`
  NEW: `- Leftovers of an app that is confirmed uninstalled (see the check below): its folders in `~/Library/Application Support`, `~/Library/Caches`, `~/Library/Containers`, `~/Library/Group Containers`, `~/Library/Preferences/<bundle-id>.plist`. Use exact folder names only. A group container shared by a vendor's apps (such as Adobe or Microsoft `UBF8T346G9.Office`) is a leftover only when no app of that vendor remains; otherwise handle it under step 5.`
- SKILL.md OLD: the whole line starting `Verify the app is really uninstalled`.
  NEW: `Before deleting any app's leftovers, prove the app is uninstalled. Search by name and by bundle ID in every install location: `ls /Applications /Applications/Utilities ~/Applications /System/Applications /System/Applications/Utilities | grep -i <name>`, `mdfind "kMDItemCFBundleIdentifier == '<bundle-id>'"`, `command -v <tool>` and `brew list | grep -i <name>` for command-line tools, and `pgrep -il <name>`. Never treat `com.apple.*` folders, `MobileSync` (iPhone backups), `AddressBook`, `CallHistoryDB` or `Knowledge` as leftovers. If you cannot tie a folder to an uninstalled app with certainty, handle it under step 5 (ask first) instead of deleting it.`
- README.md OLD: `- Leftovers of apps no longer in `/Applications``
  NEW: `- Leftovers of apps confirmed uninstalled (checked in every install location and by bundle ID)`
- Commit: `improve(stability): prove an app is uninstalled before deleting its leftovers`
- Verify:
```sh
grep -qF '/System/Applications' SKILL.md && grep -qF 'MobileSync' SKILL.md && ! grep -qF '*.com.adobe.*' SKILL.md && grep -qF 'confirmed uninstalled' README.md
```

### T2 IC-002 (stability) Exact paths, no wildcard, in the sudo command. Files: SKILL.md
- Insert a new paragraph right after the heading `## 6. Files in /Applications or /Library (need sudo)` (blank line before and after), before the paragraph that starts `Claude cannot type the password`:
  `First list the exact paths with `ls -d` and show them to the user. Write every path in full and in quotes. Never use a wildcard after an app or vendor name: `Microsoft*` also removes Word and Excel. Never leave a placeholder empty: `/Applications/*` removes every app.`
- SKILL.md OLD (line inside the ```text block): `sudo rm -rf /Applications/<App>* /Applications/Utilities/<App>* /Library/LaunchAgents/com.<vendor>.* /Library/LaunchDaemons/com.<vendor>.*`
  NEW: `sudo rm -rf "/Applications/<Exact App Name>.app" "/Library/LaunchAgents/<exact-label>.plist" "/Library/LaunchDaemons/<exact-label>.plist"`
- Commit: `improve(stability): use exact quoted paths in the sudo removal command`
- Verify:
```sh
grep -qF 'Never use a wildcard' SKILL.md && ! grep -qF '<App>*' SKILL.md && grep -qF '<Exact App Name>.app' SKILL.md
```

### T3 IC-003 (stability) Ask before emptying the Trash. Files: SKILL.md, README.md
- SKILL.md: delete the line `- `~/.Trash` contents.` (step 3).
- SKILL.md step 5: right after the paragraph starting `Downloads, Desktop, Documents` add a new paragraph:
  `Trash: show the size of `~/.Trash` and its largest items, and empty it only when the user says so. Items there can still be restored.`
- README.md: delete the line `- Contents of `~/.Trash``; in "## Asks first", after the line `- Duplicates, confirmed by identical `md5` hashes only`, add `- Emptying `~/.Trash``.
- Commit: `improve(stability): ask before emptying the Trash`
- Verify:
```sh
! grep -qF -- '- `~/.Trash` contents' SKILL.md && grep -qF 'empty it only when the user says so' SKILL.md && ! grep -qF 'Contents of `~/.Trash`' README.md && grep -qF 'Emptying `~/.Trash`' README.md
```

### T4 IC-004 (dx) README install for every supported agent. Files: README.md
- OLD: `A Claude Code skill (`mac-cleanup`) that frees disk space on a Mac safely.`
  NEW: `An agent skill (`mac-cleanup`) that frees disk space on a Mac safely. It works in Claude Code, Codex, Antigravity, OpenCode and omp.`
- Replace everything between `## Install` and `## Usage` (the bash block and `Then start a new Claude Code session.`) with: the line `Clone the repository into the skills folder of your agent, then start a new session.`; a table `| Agent | Skills folder |` with rows: Claude Code `~/.claude/skills/mac-cleanup`; Codex `~/.agents/skills/mac-cleanup`; OpenCode `~/.agents/skills/mac-cleanup` or `~/.config/opencode/skills/mac-cleanup`; Antigravity `~/.gemini/config/skills/mac-cleanup`; omp and other agents that load `SKILL.md` folders: that agent's skills folder. Then the line `Example for Claude Code:` and a bash block with `git clone https://github.com/kele-dev/Disk-CleanUp.git ~/.claude/skills/mac-cleanup`.
- OLD (under `## Requirements`): `- Claude Code`
  NEW: `- An agent that loads `SKILL.md` skills: Claude Code, Codex, Antigravity, OpenCode or omp`
- Commit: `improve(dx): document install paths for every supported agent`
- Verify:
```sh
grep -qF '~/.agents/skills/mac-cleanup' README.md && grep -qF '~/.gemini/config/skills/mac-cleanup' README.md && ! grep -qxF -- '- Claude Code' README.md
```

### T5 IC-005 (dx) Agent-neutral wording. Files: SKILL.md, README.md
- SKILL.md OLD: `Use `timeout: 300000` on large `du` runs.`
  NEW: `Large `du` runs can take minutes: give them a long timeout (for example `timeout: 300000` in Claude Code).`
- SKILL.md OLD: `- `~/Library/Application Support/Claude` and `~/.claude/plugins/marketplaces`: in use by Claude.`
  NEW: `- Files of AI coding agents: `~/Library/Application Support/Claude`, `~/.claude`, `~/.codex`, `~/.agents`, `~/.gemini`, `~/.config/opencode`, `~/.local/share/opencode`, `~/Library/Application Support/Antigravity`, and the folders of whichever agent runs this skill (such as omp). They are in use.`
- SKILL.md OLD: `Claude cannot type the password. Give the user one command in a `text` block and tell them to run it in the macOS Terminal app, not in the chat box (`!` commands there may not accept a password):`
  NEW: `The agent cannot type the password. Give the user one command in a `text` block and tell them to run it in the macOS Terminal app, not in the agent's chat box (shell escapes there, such as `!` in Claude Code, may not accept a password):`
- Keep frontmatter `allowed-tools` (other agents ignore unknown keys).
- README.md OLD: `- `~/Library/Application Support/Claude` and `~/.claude/plugins/marketplaces``
  NEW: `- Files of AI coding agents in use (Claude, Codex, Antigravity, OpenCode, omp)`
- README.md OLD: `Claude's own files` (in the `4. **Never delete**` line) NEW: `the files of AI coding agents`
- Commit: `improve(dx): make the skill wording agent-neutral`
- Verify:
```sh
! grep -qF 'Claude cannot' SKILL.md && grep -qF '~/.codex' SKILL.md && grep -qF 'AI coding agents in use' README.md && ! grep -qF "Claude's own files" README.md
```

### T6 IC-006 (stability) Safe cache deletion. Files: SKILL.md, README.md
- SKILL.md OLD: `- `~/Library/Caches/*` of apps, and `~/Library/Logs/*`.`
  NEW: `- `~/Library/Caches/<app>` of apps that are not running (check with `pgrep -il <name>`; otherwise ask the user to quit the app first), and `~/Library/Logs/*`. Skip `com.apple.*`, `CloudKit` and `com.apple.bird` (iCloud Drive): macOS and iCloud use them.`
- SKILL.md OLD: `- Package manager caches: `~/.npm/_cacache`, `~/.cache`, `~/Library/Caches/Homebrew` (or `brew cleanup`), `~/.gradle/caches`.`
  NEW: `- Package manager caches: `~/.npm/_cacache`, subfolders of `~/.cache` whose tool is not running, `~/Library/Caches/Homebrew` (or `brew cleanup`), `~/.gradle/caches`. Model and data stores under `~/.cache` (such as `huggingface` and `lm-studio`) hold large user downloads: handle them under step 5.`
- README.md OLD: `- Installer caches and app caches under `~/Library/Caches`, plus `~/Library/Logs``
  NEW: `- Installer caches and caches of apps that are not running under `~/Library/Caches` (system and iCloud caches are skipped), plus `~/Library/Logs``
- README.md: in "## Asks first" add `- Model downloads under `~/.cache` (such as Hugging Face and LM Studio)` after the Trash line.
- Commit: `improve(stability): skip system, iCloud, in-use and model caches`
- Verify:
```sh
grep -qF 'com.apple.bird' SKILL.md && grep -qF 'huggingface' SKILL.md && grep -qF 'not running' README.md && grep -qF 'Model downloads' README.md
```

### T7 IC-007 (new-features) More developer caches. Files: SKILL.md, README.md
- SKILL.md: after the line starting `- Xcode: ` (step 3) add:
  `- Xcode device support: `~/Library/Developer/Xcode/iOS DeviceSupport` (re-created when a device connects), and unavailable simulators with `xcrun simctl delete unavailable`.`
- SKILL.md step 5: right after the Trash paragraph added in T3 add a new paragraph:
  `Docker: show `docker system df` and ask before `docker system prune`; it removes stopped containers, dangling images and build cache. Never delete `Docker.raw` directly.`
- README.md OLD: `- Xcode DerivedData and CoreSimulator caches`
  NEW: `- Xcode DerivedData, CoreSimulator caches, iOS DeviceSupport, and unavailable simulators`
- README.md "## Asks first": add `- Docker containers, images and build cache (`docker system prune`)` after the Model downloads line.
- Commit: `improve(new-features): cover Xcode device support, simulators and Docker`
- Verify:
```sh
grep -qF 'simctl delete unavailable' SKILL.md && grep -qF 'docker system df' SKILL.md && grep -qF 'iOS DeviceSupport' README.md && grep -qF 'docker system prune' README.md
```

### T8 IC-008 (new-features) APFS local snapshots. Files: SKILL.md, README.md
- SKILL.md step 1 code block: add the line `tmutil listlocalsnapshots /` after the `diskutil info` line.
- SKILL.md: after the paragraph starting `Record both numbers.` add a new paragraph:
  `Local Time Machine snapshots keep deleted data until macOS purges it, so free space can lag behind deletions. If snapshots exist, tell the user that macOS frees them when space is needed. Ask before `tmutil deletelocalsnapshots <date>`; if it needs `sudo`, give it to the user as in step 6.`
- README.md OLD: `1. **Baseline**: records free space with `df` and `diskutil`, so before and after use the same unit.`
  NEW: `1. **Baseline**: records free space with `df` and `diskutil`, so before and after use the same unit, and lists local Time Machine snapshots that can hold freed space.`
- Commit: `improve(new-features): list APFS local snapshots in the baseline`
- Verify:
```sh
grep -qF 'tmutil listlocalsnapshots /' SKILL.md && grep -qF 'Time Machine snapshots' README.md
```

## Acceptance
- All 8 verify commands pass on the final tree. Frontmatter still parses:
```sh
ruby -ryaml -e 'd=YAML.safe_load(File.read(ARGV[0]).split(/^---\s*$/)[1]); abort unless d["name"]=="mac-cleanup"' SKILL.md
```
- 8 commits, each touching only its task's files.

## Risks / assumptions
- Skills-folder paths for Codex/OpenCode/Antigravity come from improvement-cycle `references/harnesses.md`; the omp path is unknown, so README says "that agent's skills folder".
- `~/.local/share/opencode` and `~/Library/Application Support/Antigravity` assumed as agent data folders; listing extra protected folders is harmless.
- Whether `tmutil deletelocalsnapshots` needs sudo is unverified; T8 routes it through step 6 if so.
