#!/usr/bin/env bash
# Quick scalability scan by Magdalena Furman, magdalenafurman.com
# Read-only. Changes nothing, never touches a database or a live site, sends nothing anywhere.
# Usage:  bash scripts/quickscan.sh [project-dir]
# Prints:  SEVERITY|ID|location|message   (code-reading leads, not measurements)
set -u
cd "${1:-.}" || { echo "INFO|SCAN|-|cannot open directory"; exit 1; }
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then git ls-files > "$TMP/all"
else find . -type f -not -path './node_modules/*' -not -path './.git/*' -not -path './.next/*' -not -path './dist/*' | sed 's|^\./||' > "$TMP/all"; fi
grep -E '\.(ts|tsx|js|jsx|mjs|py|go|java|rb|php|cs)$' "$TMP/all" | grep -vE '(^|/)(node_modules|\.next|dist|build|vendor|\.venv)/|\.min\.js$|\.(test|spec)\.|__tests__' > "$TMP/app" || true
emit() { printf '%s|%s|%s|%s\n' "$1" "$2" "$3" "$4"; }
appgrep() { [ -s "$TMP/app" ] && tr '\n' '\0' < "$TMP/app" | xargs -0 grep -HnIE "$1" 2>/dev/null; }
loc() { printf '%s' "$1" | cut -d: -f1,2; }
echo "# quick scalability scan: $(pwd)"
[ -s "$TMP/app" ] || { emit INFO SCAN "-" "no source files found"; exit 0; }

# Package files of every workspace (monorepos keep dependencies in several package.json files).
grep -E '(^|/)package\.json$' "$TMP/all" | grep -v node_modules | head -60 > "$TMP/pkgs" || true
: > "$TMP/allpkg"; [ -s "$TMP/pkgs" ] && tr '\n' '\0' < "$TMP/pkgs" | xargs -0 cat > "$TMP/allpkg" 2>/dev/null
HAS_SUPABASE=0; grep -q '@supabase/' "$TMP/allpkg" && HAS_SUPABASE=1
noscripts() { grep -vE '^([^:]*/)?(scripts?|bin|tools)/' || true; }

# 1. Queries with no limit (a limit, range or single-row lookup within 6 lines of the same statement hides the lead)
appgrep 'findMany\(|\.findAll\(|\.all\(\)|SELECT \* FROM|select\(\)\.from\(|\.select\(.\*.\)' | cut -d: -f1 | sort -u > "$TMP/unb_files"
: > "$TMP/unb"
while IFS= read -r f; do
  [ -z "$f" ] && continue
  awk -v F="$f" '
    { a[NR] = $0 }
    END {
      for (i = 1; i <= NR; i++) if (a[i] ~ /findMany\(|\.findAll\(|\.all\(\)|SELECT \* FROM|select\(\)\.from\(|\.select\(.\*.\)/) {
        ok = 0
        for (j = i; j <= i + 6 && j <= NR; j++) {
          if (j > i && a[j] ~ /^[[:space:]]*(const|let|var|return|for|if|while|await|export|function)[[:space:](]/) break
          if (a[j] ~ /take:|limit|LIMIT|first\(|\.single\(|\.maybeSingle\(|\.range\(|\.eq\([^a-zA-Z0-9_]id[^a-zA-Z0-9_]|where:[[:space:]]*\{[[:space:]]*id/) { ok = 1; break }
        }
        if (!ok) print F ":" i ":" a[i]
      }
    }' "$f" >> "$TMP/unb"
done < "$TMP/unb_files"
noscripts < "$TMP/unb" | head -5 | while IFS= read -r l; do emit MEDIUM UNBOUNDED_QUERY "$(loc "$l")" "query with no limit; check it cannot return a whole table as data grows"; done

# 2. A database call inside a loop (N+1); loops over pages or batches are skipped
tr '\n' '\0' < "$TMP/app" | xargs -0 awk '
  FNR == 1 { loop = -100 }
  /for[[:space:]]*\(|for await|\.forEach\(|\.map\(async|while[[:space:]]*\(|^[[:space:]]*for [a-z_, ]+ in / { loop = FNR; looptxt = $0 }
  FNR - loop > 0 && FNR - loop <= 6 {
    if (looptxt ~ /page|offset|batch|chunk|cursor|\.range\(|Promise\.all/ || $0 ~ /\.range\(/) next
    if ($0 ~ /await [A-Za-z_.]*(prisma|supabase|knex|pool|db)([.(]|$)|\.(findUnique|findFirst|findOne|findMany|findById|rpc|execute|query)\(|cursor\.execute|\.from\([^a-zA-Z0-9_(]/) { print FILENAME ":" FNR; loop = -100 }
  }' 2>/dev/null | noscripts | head -5 \
  | while IFS= read -r l; do emit MEDIUM N_PLUS_ONE "$l" "a database call inside a loop: possibly one query per item. Count the iterations; batch it or join it if the loop is long"; done

# 3. Database client created per request (serverless connection exhaustion). Supabase JS clients talk HTTP and are skipped.
appgrep 'new PrismaClient\(|new Pool\(|createClient\(|MongoClient\(|psycopg2\.connect' | head -8 | while IFS= read -r l; do
  f=$(printf '%s' "$l" | cut -d: -f1)
  if printf '%s' "$l" | grep -q 'createClient(' && [ "$HAS_SUPABASE" = 1 ] \
    && ! grep -qE "from ['\"](pg|postgres|mysql2?|mongodb|ioredis|redis)['\"]" "$f" 2>/dev/null; then continue; fi
  if printf '%s' "$f" | grep -qE '(route|api|handler|action|page|functions?)[./]' && ! printf '%s' "$f" | grep -qE '(lib|db|client|utils?)/'; then
    emit MEDIUM CLIENT_PER_REQUEST "$(loc "$l")" "database client created inside request code; on serverless this opens a new connection per call"
  fi
done

# 4. State kept in memory (constants such as VALID_STAGES = new Set([...]) and browser components are skipped)
tr '\n' '\0' < "$TMP/app" | xargs -0 grep -lE "^[\"']use client[\"']" 2>/dev/null > "$TMP/clientfiles" || true
skip_client() { if [ -s "$TMP/clientfiles" ]; then awk -F: 'NR==FNR { c[$0]=1; next } !($1 in c)' "$TMP/clientfiles" -; else cat; fi; }
appgrep '^(const|let|var)[[:space:]]+[a-zA-Z_]+[[:space:]]*(:[^=]+)?=[[:space:]]*new (Map|Set)(<[^>]*>)?\(' | grep -vE ':[0-9]+:(const|let|var)[[:space:]]+[A-Z][A-Z0-9_]*[[:space:]]*(:[^=]+)?=|new (Map|Set)(<[^>]*>)?\(\[|new (Map|Set)(<[^>]*>)?\(Object' | skip_client | noscripts | head -5 \
  | while IFS= read -r l; do emit MEDIUM IN_MEMORY_STATE "$(loc "$l")" "module-level state; with several instances or serverless each copy differs and is lost on restart"; done

# 5. Missing foreign-key indexes (Prisma)
P=$(grep -E 'schema\.prisma$' "$TMP/all" | head -1)
if [ -n "$P" ]; then
  awk '/^model /{m=$2;next} /^}/{m=""} m!=""&&$1~/Id$/&&$2~/^(String|Int|BigInt)/&&$0!~/@id/{fk[m","$1]=1} m!=""&&/@@index\(\[/{l=$0;while(match(l,/\[[^]]*\]/)){i=substr(l,RSTART+1,RLENGTH-2);n=split(i,p,/[ ,]+/);if(n>0)ix[m","p[1]]=1;l=substr(l,RSTART+RLENGTH)}} m!=""&&/@unique|@@unique/{for(k in fk){split(k,kv,",");if(kv[1]==m&&index($0,kv[2]))ix[k]=1}} END{for(k in fk)if(!(k in ix))print k}' "$P" | sort | head -5 | while IFS=, read -r m f; do
    emit MEDIUM MISSING_FK_INDEX "$P" "$m.$f looks like a foreign key with no @@index; lookups by it scan the table"
  done
fi
# 6. Supabase reads with no row range: PostgREST stops silently at 1,000 rows by default
if [ "$HAS_SUPABASE" = 1 ]; then
  : > "$TMP/sbr"
  grep -vE '(^|/)(scripts?|bin|tools)/' "$TMP/app" | tr '\n' '\0' | xargs -0 grep -lE '\.from\(' 2>/dev/null > "$TMP/sbr_files" || true
  while IFS= read -r f; do
    [ -z "$f" ] && continue
    awk -v F="$f" '
      { a[NR] = $0 }
      END {
        for (i = 1; i <= NR; i++) if (a[i] ~ /\.from\([^a-zA-Z0-9_(]/) {
          sel = 0; ok = 0
          for (j = i; j <= i + 9 && j <= NR; j++) {
            if (j > i && a[j] ~ /^[[:space:]]*(const|let|var|return|for|if|while|await|export|function)[[:space:](]/) break
            if (a[j] ~ /\.select\(/) sel = 1
            if (a[j] ~ /\.range\(|\.limit\(|\.single\(|\.maybeSingle\(|head:[[:space:]]*true|\.insert\(|\.update\(|\.upsert\(|\.delete\(|\.eq\([^a-zA-Z0-9_]id[^a-zA-Z0-9_]/) { ok = 1; break }
          }
          if (sel && !ok) print F ":" i ":" a[i]
        }
      }' "$f" >> "$TMP/sbr"
  done < "$TMP/sbr_files"
  NSBR=$(wc -l < "$TMP/sbr" | tr -d ' ')
  head -5 "$TMP/sbr" | while IFS= read -r l; do emit MEDIUM SUPABASE_NO_RANGE "$(loc "$l")" "Supabase read with no .range() or .limit(); it returns at most 1,000 rows by default and stops there without an error"; done
  [ "$NSBR" -gt 5 ] && emit MEDIUM SUPABASE_NO_RANGE "(more)" "$((NSBR-5)) more reads of the same shape ($NSBR in total)"
fi
echo "# end of quick scan (6 checks)"
