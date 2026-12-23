#!/usr/bin/env bash
# Strictly read-only macOS disk audit helper for the mac-cleanup skill.
# Compatible with macOS built-in /bin/bash 3.2 and standard macOS utilities.
# Performs zero write or delete operations.

set -u

usage() {
  printf '%s\n' \
    'Usage:' \
    '  audit.sh baseline [--json]' \
    '  audit.sh measure [path] [top] [--json]' \
    '  audit.sh check-app <name> [bundle-id] [--json]' \
    '  audit.sh duplicates <dir> [min_mb] [max_files] [--json]' >&2
  exit 1
}

# Portable character-by-character JSON string escaper (safe on macOS BWK awk and GNU awk)
json_escape() {
  printf '%s' "$1" | awk '
    BEGIN { ORS = "" }
    {
      if (NR > 1) printf "\\n"
      n = length($0)
      for (i = 1; i <= n; i++) {
        c = substr($0, i, 1)
        if (c == "\\") printf "\\\\"
        else if (c == "\"") printf "\\\""
        else if (c == "\t") printf "\\t"
        else if (c == "\r") printf "\\r"
        else printf "%s", c
      }
    }
  '
}

trim_whitespace() {
  printf '%s' "$1" | awk '
    { buf = (NR == 1 ? $0 : buf "\n" $0) }
    END {
      gsub(/^[ \t\r\n]+|[ \t\r\n]+$/, "", buf)
      printf "%s", buf
    }
  '
}

JSON_MODE=0
ARGS=()
for arg; do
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
  if [ "$top" -lt 1 ]; then
    printf 'ERROR: top must be at least 1\n' >&2
    exit 1
  fi

  local output=""
  local raw=""
  local list_errors=0
  local mode="priority"
  local label="macOS Priority Locations (~)"

  if [ -z "$target" ]; then
    raw="$(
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
        .cocoapods 2>&1
    )"
  else
    mode="drilldown"
    label="$target"
    case "$target" in
      -*) target="./$target" ;;
    esac
    if [ ! -e "$target" ]; then
      printf 'ERROR: Path not found: %s\n' "$label" >&2
      exit 1
    fi
    if [ -d "$target" ]; then
      raw="$(
        find -H "$target" -mindepth 1 -maxdepth 1 -print0 2>/dev/null \
          | xargs -0 du -sh -- 2>&1
      )"
      list_errors="$(find -H "$target" -mindepth 1 -maxdepth 1 2>&1 >/dev/null | wc -l | tr -d ' ')"
    else
      raw="$(du -sh -- "$target" 2>&1)"
    fi
  fi

  # du error lines start with "du: " and never appear among the items; size lines feed sort and top
  output="$(printf '%s\n' "$raw" | LC_ALL=C grep -a -v -e '^du: ' -e '^$' | sort -rh | head -n "$top")"
  local errors ignore_missing=0 skipped_count
  if [ "$mode" = "priority" ]; then
    ignore_missing=1
  fi
  errors="$(printf '%s\n' "$raw" | LC_ALL=C grep -a '^du: ')"
  skipped_count="$(printf '%s\n' "$errors" | awk -v ign="$ignore_missing" '
    /^du: / && !(ign == 1 && /No such file or directory/) { n++ }
    END { print n + 0 }
  ')"
  skipped_count=$((skipped_count + list_errors))

  if [ "$JSON_MODE" -eq 1 ]; then
    printf '{"mode":"%s","rootPath":"%s","skippedCount":%s,"items":[' "$(json_escape "$mode")" "$(json_escape "$label")" "$skipped_count"
    local first=1
    printf '%s\n' "$output" | {
      while IFS=$'\t' read -r sz pth; do
        [ -z "$sz" ] && continue
        if [ "$first" -eq 0 ]; then printf ','; fi
        first=0
        printf '{"size":"%s","path":"%s"}' "$(json_escape "$sz")" "$(json_escape "$pth")"
      done
    }
    printf ']}\n'
    return 0
  fi

  printf '=== Measure (%s): %s ===\n' "$mode" "$label"
  if [ -n "$output" ]; then
    printf '%s\n' "$output"
  else
    printf '(no readable items or permission denied)\n'
  fi
  if [ "$skipped_count" -gt 0 ]; then
    printf 'Note: %s items could not be read, so sizes or matches may be incomplete. Full Disk Access for the terminal app (System Settings > Privacy & Security) gives full numbers.\n' "$skipped_count"
  fi
}

# List entries up to three levels below an install root, as paths relative to it.
# Covers vendor subfolders such as Setapp; never opens an .app bundle.
list_install_entries() {
  ( cd "$1" 2>/dev/null && find . -mindepth 1 -maxdepth 3 -name '*.app' -prune -print -o -print 2>/dev/null )
}

do_check_app() {
  if [ "${#ARGS[@]}" -lt 2 ]; then
    printf 'ERROR: check-app requires <name>\n' >&2
    exit 1
  fi

  local raw_name="${ARGS[1]}"
  local name
  name="$(trim_whitespace "$raw_name")"
  local bundle_id=""
  if [ "${#ARGS[@]}" -ge 3 ]; then
    bundle_id="$(trim_whitespace "${ARGS[2]}")"
  fi

  # Short, whitespace-only, or wildcard names cannot safely prove an app is uninstalled
  case "$name" in
    ''|?|??|*'*'*|*'?'*|*'['*|*']'*)
      if [ "$JSON_MODE" -eq 1 ]; then
        printf '{"name":"%s","bundleId":"%s","verdict":"AMBIGUOUS","matches":[],"warnings":["Name is empty, too short (< 3 chars), or contains wildcards"]}\n' \
          "$(json_escape "$name")" "$(json_escape "$bundle_id")"
      else
        printf '=== CheckApp: %s ===\n' "$name"
        printf 'Verdict : AMBIGUOUS\n'
        printf 'Warning : Name is empty, too short (< 3 chars), or contains wildcards; ask user before deleting leftovers.\n'
      fi
      return 0
      ;;
  esac

  local matches=""
  local warnings=""
  local found=0

  if [ ! -d "/Applications" ] || [ ! -r "/Applications" ]; then
    warnings="${warnings}Could not read /Applications"$'\n'
  fi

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

  if [ -n "$bundle_id" ]; then
    case "$bundle_id" in
      *[!A-Za-z0-9._-]*)
        warnings="${warnings}Invalid bundle_id characters; skipped mdfind for ${bundle_id}"$'\n'
        ;;
      *)
        if command -v mdfind >/dev/null 2>&1; then
          local md_out md_matches
          if md_out="$(mdfind "kMDItemCFBundleIdentifier == '${bundle_id}'" 2>/dev/null)"; then
            if [ -n "$md_out" ]; then
              found=1
              md_matches="$(printf '%s\n' "$md_out" | while IFS= read -r line; do
                [ -z "$line" ] && continue
                printf '[mdfind] %s\n' "$line"
              done)"
              if [ -n "$md_matches" ]; then
                matches="${matches}${md_matches}"$'\n'
              fi
            else
              case "$(mdutil -s / 2>/dev/null)" in
                *"Indexing enabled"*) ;;
                *)
                  warnings="${warnings}Spotlight indexing is not confirmed as enabled; an empty mdfind result proves nothing"$'\n'
                  ;;
              esac
            fi
          else
            warnings="${warnings}mdfind query failed for ${bundle_id}"$'\n'
          fi
        else
          warnings="${warnings}mdfind unavailable"$'\n'
        fi
        ;;
    esac
  else
    warnings="${warnings}No bundle ID given; Spotlight was not checked"$'\n'
  fi

  local cli_path
  cli_path="$(command -v -- "$name" 2>/dev/null || true)"
  if [ -n "$cli_path" ]; then
    found=1
    matches="${matches}[CLI] ${cli_path}"$'\n'
  fi

  if command -v brew >/dev/null 2>&1; then
    local brew_list brew_hits brew_matches
    if brew_list="$(brew list 2>/dev/null)"; then
      brew_hits="$(printf '%s\n' "$brew_list" | grep -iF -- "$name" || true)"
      if [ -n "$brew_hits" ]; then
        found=1
        brew_matches="$(printf '%s\n' "$brew_hits" | while IFS= read -r line; do
          [ -z "$line" ] && continue
          printf '[Homebrew] %s\n' "$line"
        done)"
        if [ -n "$brew_matches" ]; then
          matches="${matches}${brew_matches}"$'\n'
        fi
      fi
    else
      warnings="${warnings}Could not query Homebrew packages via brew list"$'\n'
    fi
  fi

  local ps_out proc_hits proc_matches
  if ps_out="$(ps -eo pid=,comm= 2>/dev/null)"; then
    proc_hits="$(printf '%s\n' "$ps_out" | grep -iF -- "$name" || true)"
    if [ -n "$proc_hits" ]; then
      found=1
      proc_matches="$(printf '%s\n' "$proc_hits" | while IFS= read -r line; do
        [ -z "$line" ] && continue
        printf '[Process] %s\n' "$line"
      done)"
      if [ -n "$proc_matches" ]; then
        matches="${matches}${proc_matches}"$'\n'
      fi
    fi
  else
    warnings="${warnings}Could not inspect running processes via ps"$'\n'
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
    printf '%s\n' "$matches" | {
      while IFS= read -r line; do
        [ -z "$line" ] && continue
        if [ "$first" -eq 0 ]; then printf ','; fi
        first=0
        printf '"%s"' "$(json_escape "$line")"
      done
    }
    printf '],"warnings":['
    first=1
    printf '%s\n' "$warnings" | {
      while IFS= read -r line; do
        [ -z "$line" ] && continue
        if [ "$first" -eq 0 ]; then printf ','; fi
        first=0
        printf '"%s"' "$(json_escape "$line")"
      done
    }
    printf ']}\n'
    return 0
  fi

  printf '=== CheckApp: %s ===\n' "$name"
  printf 'Verdict : %s\n' "$verdict"
  if [ -n "$matches" ]; then
    printf 'Matches :\n'
    printf '%s\n' "$matches" | while IFS= read -r line; do
      [ -z "$line" ] && continue
      printf '  - %s\n' "$line"
    done
  else
    printf 'Matches : none\n'
  fi
  if [ -n "$warnings" ]; then
    printf 'Warnings:\n'
    printf '%s\n' "$warnings" | while IFS= read -r line; do
      [ -z "$line" ] && continue
      printf '  - %s\n' "$line"
    done
  fi
}

# Prints the Spotlight page count for document types that have one; prints nothing otherwise.
page_count() {
  local base ext pages mdls_path
  base="${1##*/}"
  case "$base" in
    *.*) ext="$(printf '%s' "${base##*.}" | tr '[:upper:]' '[:lower:]')" ;;
    *) return 0 ;;
  esac
  case "$ext" in
    pdf|doc|docx|ppt|pptx|pages|key|rtf) ;;
    *) return 0 ;;
  esac
  if ! command -v mdls >/dev/null 2>&1; then
    return 0
  fi
  mdls_path="$1"
  case "$mdls_path" in
    -*) mdls_path="./$mdls_path" ;;
  esac
  pages="$(mdls -raw -name kMDItemNumberOfPages -- "$mdls_path" 2>/dev/null || true)"
  case "$pages" in
    ''|*[!0-9]*) return 0 ;;
  esac
  printf '%s' "$pages"
}

do_duplicates() {
  if [ "${#ARGS[@]}" -lt 2 ]; then
    printf 'ERROR: duplicates requires <dir>\n' >&2
    exit 1
  fi

  local target="${ARGS[1]}"
  case "$target" in
    -*) target="./$target" ;;
  esac
  local min_mb="1"
  if [ "${#ARGS[@]}" -ge 3 ]; then
    min_mb="${ARGS[2]}"
  fi
  local max_files="5000"
  if [ "${#ARGS[@]}" -ge 4 ]; then
    max_files="${ARGS[3]}"
  fi

  if ! printf '%s' "$min_mb" | grep -Eq '^[0-9]+(\.[0-9]+)?$'; then
    printf 'ERROR: min_mb must be a non-negative number: %s\n' "$min_mb" >&2
    exit 1
  fi

  if ! printf '%s' "$max_files" | awk '/^[0-9]+$/ && $0 + 0 > 0 { ok = 1 } END { exit !ok }'; then
    printf 'ERROR: max_files must be a positive integer: %s\n' "$max_files" >&2
    exit 1
  fi

  if [ ! -d "$target" ]; then
    printf 'ERROR: Directory not found: %s\n' "$target" >&2
    exit 1
  fi

  local min_bytes min_mb_out
  min_bytes="$(awk -v m="$min_mb" 'BEGIN { printf "%.0f", m * 1048576 }')"
  min_mb_out="$(awk -v m="$min_mb" 'BEGIN { printf "%.10g", m + 0 }')"

  # Paths with a tab or newline cannot pass through the tab-separated pipeline: skip them and count them
  local tab odd
  tab="$(printf '\t')"
  odd=$'*[\t\n]*'

  # Collect eligible files (size, modified date, path), then keep the largest max_files
  local eligible_all eligible_count all_files scanned_count
  eligible_all="$(
    find -H "$target" -type f ! -path "$odd" -print0 2>/dev/null \
      | xargs -0 stat -f "%z${tab}%Sm${tab}%N" -t '%Y-%m-%d %H:%M' -- 2>/dev/null \
      | awk -F '\t' -v minb="$min_bytes" '$1 + 0 >= minb + 0 && NF >= 3 { print }'
  )"
  eligible_count="$(printf '%s\n' "$eligible_all" | awk -F '\t' 'NF >= 3 { n++ } END { print n + 0 }')"
  all_files="$(
    printf '%s\n' "$eligible_all" | LC_ALL=C sort -t "$tab" -k1,1nr -k3,3 \
      | awk -F '\t' -v cap="$max_files" 'NF >= 3 && ++n <= cap { print }'
  )"
  scanned_count="$(printf '%s\n' "$all_files" | awk -F '\t' 'NF >= 3 { n++ } END { print n + 0 }')"

  local file_cap_reached=false
  if [ "$eligible_count" -gt "$max_files" ]; then
    file_cap_reached=true
  fi

  local skipped_names
  skipped_names="$(find -H "$target" -type f -path "$odd" -print0 2>/dev/null | tr -dc '\0' | wc -c | tr -d ' ')"

  # Folders that find cannot read are counted as skipped
  local find_errors
  find_errors="$(find -H "$target" -type f 2>&1 >/dev/null | wc -l | tr -d ' ')"

  local candidates
  candidates="$(
    printf '%s\n' "$all_files" | awk -F '\t' '
      NF >= 3 {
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

  local hashed
  hashed="$(printf '%s\n' "$candidates" | while IFS=$'\t' read -r fsize fdate fpath; do
    [ -z "$fpath" ] && continue
    h="$(md5 -q -- "$fpath" 2>/dev/null || true)"
    if [ -z "$h" ]; then
      printf '__MD5_UNREADABLE__\n'
      continue
    fi
    printf '%s\t%s\t%s\t%s\n' "$h" "$fsize" "$fdate" "$fpath"
  done)"

  # Unreadable files come out of the subshell as marker rows: count them, then remove them before grouping
  local md5_skipped skipped_count
  md5_skipped="$(printf '%s\n' "$hashed" | awk '$0 == "__MD5_UNREADABLE__" { n++ } END { print n + 0 }')"
  hashed="$(printf '%s\n' "$hashed" | awk -F '\t' '$0 != "__MD5_UNREADABLE__" && NF >= 4 { print }')"
  skipped_count=$((find_errors + md5_skipped))

  # Exact groups: largest size first, then hash, then path (members of one group stay adjacent)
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
    ' | LC_ALL=C sort -t "$tab" -k2,2nr -k1,1 -k4,4
  )"

  # Detect similar-name non-identical pairs (normalized stem + extension, excluding same-hash pairs, capped at 200)
  # The awk step prints a marker line that carries the truncation flag; it is removed below.
  local similar_raw
  similar_raw="$(
    printf '%s\n__EXACT_SEP__\n%s\n' "$exact_out" "$all_files" | awk -F '\t' '
      BEGIN { in_files = 0; pair_count = 0; max_pairs = 200; max_group = 25; truncated = 0 }
      $0 == "__EXACT_SEP__" { in_files = 1; next }
      !in_files && NF >= 4 { exact_hash[$4] = $1; next }
      in_files && NF >= 3 {
        fpath = $3
        n = split(fpath, parts, "/")
        fname = parts[n]
        ext = ""
        stem = fname
        if (match(fname, /\.[^.]+$/)) {
          ext = tolower(substr(fname, RSTART))
          stem = substr(fname, 1, RSTART - 1)
        }
        norm = tolower(stem)
        gsub(/([ \t]*\([0-9]+\)|[-_ ](copy|final|rev[0-9]*|v[0-9]+|backup|old|new|draft|edited|[0-9]{4}[-_]?[0-9]{2}[-_]?[0-9]{2}))+$/, "", norm)
        gsub(/^[ \t]+|[ \t]+$/, "", norm)
        if (length(norm) < 2) next
        gk = norm "|" ext
        gcnt[gk]++
        if (gcnt[gk] <= max_group) {
          gpath[gk, gcnt[gk]] = fpath
          gsize[gk, gcnt[gk]] = $1
          gdate[gk, gcnt[gk]] = $2
        }
      }
      END {
        for (gk in gcnt) {
          c = gcnt[gk]
          if (c < 2) continue
          if (c > max_group) { c = max_group; truncated = 1 }
          for (i = 1; i <= c; i++) {
            for (j = i + 1; j <= c; j++) {
              pa = gpath[gk, i]
              pb = gpath[gk, j]
              if ((pa in exact_hash) && (pb in exact_hash) && exact_hash[pa] == exact_hash[pb]) continue
              if (pair_count >= max_pairs) { truncated = 1; continue }
              printf "%s\t%s\t%s\t%s\t%s\t%s\n", pa, gsize[gk, i], gdate[gk, i], pb, gsize[gk, j], gdate[gk, j]
              pair_count++
            }
          }
        }
        printf "__SIMILAR_TRUNCATED__%d\n", truncated
      }
    '
  )"

  local similar_trunc=false similar_out
  if printf '%s\n' "$similar_raw" | grep -qx '__SIMILAR_TRUNCATED__1'; then
    similar_trunc=true
  fi
  similar_out="$(printf '%s\n' "$similar_raw" | grep -v -x '__SIMILAR_TRUNCATED__[01]' || true)"

  if [ "$JSON_MODE" -eq 1 ]; then
    printf '{"rootPath":"%s","minSizeMB":%s,"scannedFiles":%s,"fileCapReached":%s,"skippedNames":%s,"skippedCount":%s,"similarPairsTruncated":%s,"exactDuplicateFiles":[' \
      "$(json_escape "$target")" "$min_mb_out" "$scanned_count" "$file_cap_reached" "$skipped_names" "$skipped_count" "$similar_trunc"
    local first=1
    printf '%s\n' "$exact_out" | {
      while IFS=$'\t' read -r h fsize fdate fpath; do
        [ -z "$fpath" ] && continue
        if [ "$first" -eq 0 ]; then printf ','; fi
        first=0
        printf '{"hash":"%s","sizeBytes":%s,"modified":"%s","path":"%s"}' \
          "$(json_escape "$h")" "$fsize" "$(json_escape "$fdate")" "$(json_escape "$fpath")"
      done
    }
    printf '],"similarNamePairs":['
    first=1
    printf '%s\n' "$similar_out" | {
      while IFS=$'\t' read -r pa sa da pb sb db; do
        [ -z "$pa" ] && continue
        if [ "$first" -eq 0 ]; then printf ','; fi
        first=0
        pages_a="$(page_count "$pa")"
        pages_b="$(page_count "$pb")"
        if [ -z "$pages_a" ]; then pages_a="null"; fi
        if [ -z "$pages_b" ]; then pages_b="null"; fi
        printf '{"pathA":"%s","sizeA":%s,"modifiedA":"%s","pagesA":%s,"pathB":"%s","sizeB":%s,"modifiedB":"%s","pagesB":%s}' \
          "$(json_escape "$pa")" "$sa" "$(json_escape "$da")" "$pages_a" \
          "$(json_escape "$pb")" "$sb" "$(json_escape "$db")" "$pages_b"
      done
    }
    printf ']}\n'
    return 0
  fi

  printf '=== Duplicates: %s (min %s MB) ===\n' "$target" "$min_mb_out"
  if [ -z "$exact_out" ]; then
    printf 'Exact MD5 duplicates: none found\n'
  else
    printf 'Exact MD5 duplicate candidates (grouped by hash):\n'
    local cur_hash=""
    printf '%s\n' "$exact_out" | {
      while IFS=$'\t' read -r h fsize fdate fpath; do
        [ -z "$fpath" ] && continue
        if [ "$h" != "$cur_hash" ]; then
          cur_hash="$h"
          printf '  Hash %s (%s bytes):\n' "$h" "$fsize"
        fi
        printf '    - %s [%s]\n' "$fpath" "$fdate"
      done
    }
  fi

  if [ -z "$similar_out" ]; then
    printf 'Similar-name non-identical pairs (user must choose): none found\n'
  else
    printf 'Similar-name non-identical pairs (user must choose):\n'
    printf '%s\n' "$similar_out" | while IFS=$'\t' read -r pa sa da pb sb db; do
      [ -z "$pa" ] && continue
      pages_a="$(page_count "$pa")"
      pages_b="$(page_count "$pb")"
      note_a=""
      note_b=""
      if [ -n "$pages_a" ]; then note_a=", ${pages_a} pages"; fi
      if [ -n "$pages_b" ]; then note_b=", ${pages_b} pages"; fi
      printf '  - %s (%s bytes, %s%s)  vs  %s (%s bytes, %s%s)\n' "$pa" "$sa" "$da" "$note_a" "$pb" "$sb" "$db" "$note_b"
    done
  fi

  if [ "$file_cap_reached" = true ]; then
    printf 'Note: file cap reached: %s of %s eligible files were scanned (largest first); the result is incomplete. Narrow the folder or raise max_files.\n' "$scanned_count" "$eligible_count"
  fi
  if [ "$skipped_names" -gt 0 ]; then
    printf 'Note: %s file(s) skipped because their names contain a tab or newline; the result is incomplete.\n' "$skipped_names"
  fi
  if [ "$skipped_count" -gt 0 ]; then
    printf 'Note: %s items could not be read, so sizes or matches may be incomplete. Full Disk Access for the terminal app (System Settings > Privacy & Security) gives full numbers.\n' "$skipped_count"
  fi
  if [ "$similar_trunc" = true ]; then
    printf 'Note: similar-name pair list truncated (limit 200 pairs, 25 files per name group); the result is incomplete.\n'
  fi
}

case "$ACTION" in
  baseline)   do_baseline ;;
  measure)    do_measure ;;
  check-app)  do_check_app ;;
  duplicates) do_duplicates ;;
  *)          usage ;;
esac
