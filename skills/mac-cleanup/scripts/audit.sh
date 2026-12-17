#!/usr/bin/env bash
# Strictly read-only macOS disk audit helper for the mac-cleanup skill.
# Compatible with macOS built-in /bin/bash 3.2 and standard macOS utilities.
# Performs zero write or delete operations.

set -u

usage() {
  cat <<'EOF' >&2
Usage:
  audit.sh baseline [--json]
  audit.sh measure [path] [top] [--json]
  audit.sh check-app <name> [bundle-id] [--json]
  audit.sh duplicates <dir> [min_mb] [--json]
EOF
  exit 1
}

json_escape() {
  printf '%s' "$1" | awk '
    BEGIN { ORS="" }
    {
      gsub(/\\/, "\\\\")
      gsub(/"/, "\\\"")
      gsub(/\t/, "\\t")
      if (NR > 1) printf "\\n"
      printf "%s", $0
    }
  '
}

JSON_MODE=0
ARGS=()
for arg in "$@"; do
  if [ "$arg" = "--json" ]; then
    JSON_MODE=1
  else
    ARGS+=("$arg")
  fi
done

if [ "${#ARGS[@]}" -lt 1 ]; then
  usage
fi

ACTION="${ARGS[0]}"

do_baseline() {
  local df_line diskutil_lines snapshots
  df_line="$(df -h / 2>/dev/null | tail -1)"
  diskutil_lines="$(diskutil info / 2>/dev/null | grep -E 'Container (Total|Free)' || true)"
  snapshots="$(tmutil listlocalsnapshots / 2>/dev/null || true)"

  if [ "$JSON_MODE" -eq 1 ]; then
    printf '{"df":"%s","diskutil":"%s","localSnapshots":"%s"}\n' \
      "$(json_escape "$df_line")" \
      "$(json_escape "$diskutil_lines")" \
      "$(json_escape "$snapshots")"
    return 0
  fi

  printf '=== Baseline (/) ===\n'
  printf 'df (GiB)        : %s\n' "$df_line"
  if [ -n "$diskutil_lines" ]; then
    printf 'diskutil (GB)   :\n%s\n' "$diskutil_lines"
  else
    printf 'diskutil (GB)   : unavailable\n'
  fi
  if [ -n "$snapshots" ]; then
    printf 'Local Snapshots :\n%s\n' "$snapshots"
  else
    printf 'Local Snapshots : none\n'
  fi
}

do_measure() {
  local target=""
  local top="15"
  if [ "${#ARGS[@]}" -ge 2 ]; then
    target="${ARGS[1]}"
  fi
  if [ "${#ARGS[@]}" -ge 3 ]; then
    top="${ARGS[2]}"
  fi

  case "$top" in
    ''|*[!0-9]*)
      printf 'ERROR: top must be a positive integer\n' >&2
      exit 1
      ;;
  esac

  local output=""
  local mode="priority"
  local label="macOS Priority Locations (~)"

  if [ -z "$target" ]; then
    output="$(
      cd "$HOME" 2>/dev/null && du -sh \
        Library/Caches \
        Library/Developer \
        "Library/Application Support" \
        Library/Containers \
        "Library/Group Containers" \
        Library/Logs \
        Downloads \
        Desktop \
        Documents \
        Movies \
        Music \
        Pictures \
        .Trash \
        .npm \
        .cache \
        .gradle \
        .cocoapods 2>/dev/null | sort -rh | head -n "$top"
    )"
  else
    mode="drilldown"
    label="$target"
    if [ ! -e "$target" ]; then
      printf 'ERROR: Path not found: %s\n' "$target" >&2
      exit 1
    fi
    if [ -d "$target" ]; then
      output="$(
        find "$target" -mindepth 1 -maxdepth 1 -print0 2>/dev/null \
          | xargs -0 du -sh 2>/dev/null \
          | sort -rh \
          | head -n "$top"
      )"
    else
      output="$(du -sh "$target" 2>/dev/null)"
    fi
  fi

  if [ "$JSON_MODE" -eq 1 ]; then
    printf '{"mode":"%s","rootPath":"%s","items":[' "$(json_escape "$mode")" "$(json_escape "$label")"
    local first=1
    while IFS=$'\t' read -r sz pth; do
      [ -z "$sz" ] && continue
      if [ "$first" -eq 0 ]; then printf ','; fi
      first=0
      printf '{"size":"%s","path":"%s"}' "$(json_escape "$sz")" "$(json_escape "$pth")"
    done <<EOF
$output
EOF
    printf ']}\n'
    return 0
  fi

  printf '=== Measure (%s): %s ===\n' "$mode" "$label"
  if [ -n "$output" ]; then
    printf '%s\n' "$output"
  else
    printf '(no readable items or permission denied)\n'
  fi
}

do_check_app() {
  if [ "${#ARGS[@]}" -lt 2 ]; then
    printf 'ERROR: check-app requires <name>\n' >&2
    exit 1
  fi

  local name="${ARGS[1]}"
  local bundle_id=""
  if [ "${#ARGS[@]}" -ge 3 ]; then
    bundle_id="${ARGS[2]}"
  fi

  # Short or wildcard names cannot safely prove an app is uninstalled
  case "$name" in
    ''|?|??|*'*'*|*'?'*)
      if [ "$JSON_MODE" -eq 1 ]; then
        printf '{"name":"%s","bundleId":"%s","verdict":"AMBIGUOUS","matches":[],"warnings":["Name too short (< 3 chars) or contains wildcards"]}\n' \
          "$(json_escape "$name")" "$(json_escape "$bundle_id")"
      else
        printf '=== CheckApp: %s ===\n' "$name"
        printf 'Verdict : AMBIGUOUS\n'
        printf 'Warning : Name is too short (< 3 chars) or contains wildcards; ask user before deleting leftovers.\n'
      fi
      return 0
      ;;
  esac

  local matches=""
  local warnings=""
  local found=0

  local dir entry
  for dir in "/Applications" "/Applications/Utilities" "$HOME/Applications" "/System/Applications" "/System/Applications/Utilities"; do
    if [ -d "$dir" ]; then
      entry="$(ls "$dir" 2>/dev/null | grep -iF -- "$name" || true)"
      if [ -n "$entry" ]; then
        found=1
        while IFS= read -r line; do
          [ -z "$line" ] && continue
          matches="${matches}[AppDir] ${dir}/${line}"$'\n'
        done <<EOF
$entry
EOF
      fi
    fi
  done

  if [ -n "$bundle_id" ]; then
    if command -v mdfind >/dev/null 2>&1; then
      local md_out
      md_out="$(mdfind "kMDItemCFBundleIdentifier == '${bundle_id}'" 2>/dev/null || true)"
      if [ -n "$md_out" ]; then
        found=1
        while IFS= read -r line; do
          [ -z "$line" ] && continue
          matches="${matches}[mdfind] ${line}"$'\n'
        done <<EOF
$md_out
EOF
      fi
    else
      warnings="${warnings}mdfind unavailable"$'\n'
    fi
  fi

  local cli_path
  cli_path="$(command -v "$name" 2>/dev/null || true)"
  if [ -n "$cli_path" ]; then
    found=1
    matches="${matches}[CLI] ${cli_path}"$'\n'
  fi

  if command -v brew >/dev/null 2>&1; then
    local brew_hits
    brew_hits="$(brew list 2>/dev/null | grep -iF -- "$name" || true)"
    if [ -n "$brew_hits" ]; then
      found=1
      while IFS= read -r line; do
        [ -z "$line" ] && continue
        matches="${matches}[Homebrew] ${line}"$'\n'
      done <<EOF
$brew_hits
EOF
    fi
  fi

  local proc_hits
  proc_hits="$(pgrep -il -- "$name" 2>/dev/null || true)"
  if [ -n "$proc_hits" ]; then
    found=1
    while IFS= read -r line; do
      [ -z "$line" ] && continue
      matches="${matches}[Process] ${line}"$'\n'
    done <<EOF
$proc_hits
EOF
  fi

  local verdict="NOT_FOUND"
  if [ "$found" -eq 1 ]; then
    verdict="INSTALLED"
  elif [ -n "$warnings" ]; then
    verdict="AMBIGUOUS"
  fi

  if [ "$JSON_MODE" -eq 1 ]; then
    printf '{"name":"%s","bundleId":"%s","verdict":"%s","matches":[' \
      "$(json_escape "$name")" "$(json_escape "$bundle_id")" "$verdict"
    local first=1
    while IFS= read -r line; do
      [ -z "$line" ] && continue
      if [ "$first" -eq 0 ]; then printf ','; fi
      first=0
      printf '"%s"' "$(json_escape "$line")"
    done <<EOF
$matches
EOF
    printf '],"warnings":['
    first=1
    while IFS= read -r line; do
      [ -z "$line" ] && continue
      if [ "$first" -eq 0 ]; then printf ','; fi
      first=0
      printf '"%s"' "$(json_escape "$line")"
    done <<EOF
$warnings
EOF
    printf ']}\n'
    return 0
  fi

  printf '=== CheckApp: %s ===\n' "$name"
  printf 'Verdict : %s\n' "$verdict"
  if [ -n "$matches" ]; then
    printf 'Matches :\n'
    while IFS= read -r line; do
      [ -z "$line" ] && continue
      printf '  - %s\n' "$line"
    done <<EOF
$matches
EOF
  else
    printf 'Matches : none\n'
  fi
  if [ -n "$warnings" ]; then
    printf 'Warnings:\n'
    while IFS= read -r line; do
      [ -z "$line" ] && continue
      printf '  - %s\n' "$line"
    done <<EOF
$warnings
EOF
  fi
}

do_duplicates() {
  if [ "${#ARGS[@]}" -lt 2 ]; then
    printf 'ERROR: duplicates requires <dir>\n' >&2
    exit 1
  fi

  local target="${ARGS[1]}"
  local min_mb="1"
  if [ "${#ARGS[@]}" -ge 3 ]; then
    min_mb="${ARGS[2]}"
  fi

  if [ ! -d "$target" ]; then
    printf 'ERROR: Directory not found: %s\n' "$target" >&2
    exit 1
  fi

  local min_bytes
  min_bytes="$(awk -v m="$min_mb" 'BEGIN { printf "%.0f", m * 1048576 }')"

  # Collect size-collision candidates via pipeline (no temp files)
  local candidates
  candidates="$(
    find "$target" -type f -print0 2>/dev/null \
      | xargs -0 stat -f '%z	%Sm	%N' -t '%Y-%m-%d %H:%M' 2>/dev/null \
      | awk -F '\t' -v minb="$min_bytes" '
          $1 + 0 >= minb + 0 {
            cnt[$1]++
            lines[NR] = $0
            sz[NR] = $1
          }
          END {
            for (i = 1; i <= NR; i++) {
              if (i in lines && cnt[sz[i]] >= 2) print lines[i]
            }
          }
        '
  )"

  local hashed=""
  while IFS=$'\t' read -r fsize fdate fpath; do
    [ -z "$fpath" ] && continue
    local h
    h="$(md5 -q "$fpath" 2>/dev/null || true)"
    [ -z "$h" ] && continue
    hashed="${hashed}${h}"$'\t'"${fsize}"$'\t'"${fdate}"$'\t'"${fpath}"$'\n'
  done <<EOF
$candidates
EOF

  local exact_out
  exact_out="$(
    printf '%s' "$hashed" | awk -F '\t' '
      NF >= 4 {
        cnt[$1]++
        rows[NR] = $0
        key[NR] = $1
      }
      END {
        for (i = 1; i <= NR; i++) {
          if (i in rows && cnt[key[i]] >= 2) print rows[i]
        }
      }
    ' | sort
  )"

  if [ "$JSON_MODE" -eq 1 ]; then
    printf '{"rootPath":"%s","minSizeMB":%s,"exactDuplicateFiles":[' \
      "$(json_escape "$target")" "$min_mb"
    local first=1
    while IFS=$'\t' read -r h fsize fdate fpath; do
      [ -z "$fpath" ] && continue
      if [ "$first" -eq 0 ]; then printf ','; fi
      first=0
      printf '{"hash":"%s","sizeBytes":%s,"modified":"%s","path":"%s"}' \
        "$(json_escape "$h")" "$fsize" "$(json_escape "$fdate")" "$(json_escape "$fpath")"
    done <<EOF
$exact_out
EOF
    printf ']}\n'
    return 0
  fi

  printf '=== Duplicates: %s (min %s MB) ===\n' "$target" "$min_mb"
  if [ -z "$exact_out" ]; then
    printf 'Exact MD5 duplicates: none found\n'
  else
    printf 'Exact MD5 duplicate candidates (grouped by hash):\n'
    local cur_hash=""
    while IFS=$'\t' read -r h fsize fdate fpath; do
      [ -z "$fpath" ] && continue
      if [ "$h" != "$cur_hash" ]; then
        cur_hash="$h"
        printf '  Hash %s (%s bytes):\n' "$h" "$fsize"
      fi
      local pages=""
      if command -v mdls >/dev/null 2>&1; then
        pages="$(mdls -raw -name kMDItemNumberOfPages "$fpath" 2>/dev/null || true)"
        if [ "$pages" = "(null)" ] || [ -z "$pages" ]; then
          pages=""
        else
          pages=", ${pages} pages"
        fi
      fi
      printf '    - %s [%s%s]\n' "$fpath" "$fdate" "$pages"
    done <<EOF
$exact_out
EOF
  fi
}

case "$ACTION" in
  baseline)   do_baseline ;;
  measure)    do_measure ;;
  check-app)  do_check_app ;;
  duplicates) do_duplicates ;;
  *)          usage ;;
esac
