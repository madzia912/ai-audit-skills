#!/usr/bin/env bash
# Quick architecture scan by Magdalena Furman, magdalenafurman.com
# Read-only. Changes nothing and sends nothing anywhere.
# Usage:  bash scripts/quickscan.sh [project-dir]
# Prints:  SEVERITY|ID|location|message   (leads to check, not verdicts)
set -u
cd "${1:-.}" || { echo "INFO|SCAN|-|cannot open directory"; exit 1; }
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
IS_GIT=0
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then IS_GIT=1; git ls-files > "$TMP/all"
else find . -type f -not -path './node_modules/*' -not -path './.git/*' -not -path './.next/*' -not -path './dist/*' | sed 's|^\./||' > "$TMP/all"; fi
EXT='\.(ts|tsx|js|jsx|mjs|py|go|java|kt|rb|php|rs|cs|vue|svelte)$'
grep -E "$EXT" "$TMP/all" | grep -vE '(^|/)(node_modules|\.next|dist|build|vendor|generated|migrations?)/|\.(test|spec)\.|__tests__|(^|/)tests?/|\.d\.ts$' > "$TMP/src" || true
grep -E "$EXT" "$TMP/all" | grep -E '\.(test|spec)\.|__tests__|(^|/)tests?/' > "$TMP/tests" || true
emit() { printf '%s|%s|%s|%s\n' "$1" "$2" "$3" "$4"; }
NSRC=$(wc -l < "$TMP/src" | tr -d ' '); NTEST=$(wc -l < "$TMP/tests" | tr -d ' ')
echo "# quick architecture scan: $(pwd)"
[ "$NSRC" -eq 0 ] && { emit INFO SCAN "-" "no source files found"; exit 0; }

# 1. Oversized files
tr '\n' '\0' < "$TMP/src" | xargs -0 wc -l 2>/dev/null | grep -v ' total$' | sort -rn > "$TMP/sizes"
emit INFO SIZE "-" "$NSRC source files, $(awk '{s+=$1} END{print s+0}' "$TMP/sizes") lines"
awk '$1>800 {print $1, $2}' "$TMP/sizes" | head -5 | while read -r n f; do emit HIGH GOD_FILE "$f" "$n lines; files this large usually mix several responsibilities"; done

# 2. Most-changed files (needs git history)
if [ "$IS_GIT" = 1 ] && [ "$(git rev-list --count HEAD 2>/dev/null || echo 0)" -gt 5 ]; then
  git log --since="6 months ago" --name-only --pretty=format: 2>/dev/null | grep -v '^$' | grep -Fxf "$TMP/src" | sort | uniq -c | sort -rn | head -3 \
    | while read -r n f; do [ -n "${f:-}" ] && emit INFO HOTSPOT "$f" "changed in $n commits in the last 6 months"; done
fi

# 3. Tests
if [ "$NSRC" -ge 10 ] && [ "$NTEST" -eq 0 ]; then emit HIGH NO_TESTS "-" "no test files found in a project of $NSRC source files"
else emit INFO TESTS "-" "$NTEST test files for $NSRC source files"; fi

# 4. Database access inside UI files
grep -E '(^|/)(components?|ui|views?|pages|screens)/' "$TMP/src" > "$TMP/ui" || true
if [ -s "$TMP/ui" ]; then
  tr '\n' '\0' < "$TMP/ui" | xargs -0 grep -lE "from ['\"].*(prisma|supabase|drizzle|knex|mongoose)|\\b(prisma|db)\\.[a-zA-Z]+\\.(find|create|update|delete)" 2>/dev/null | head -5 \
    | while IFS= read -r f; do emit MEDIUM DB_IN_UI "$f" "database access inside a UI file; rules end up scattered"; done
fi

# 5. README
ls README* >/dev/null 2>&1 || emit MEDIUM NO_README "-" "no README; a new engineer cannot start without asking someone"
echo "# end of quick scan (5 checks)"
