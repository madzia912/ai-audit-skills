#!/usr/bin/env bash
# Quick security scan by Magdalena Furman, magdalenafurman.com
#
# Read-only. Changes nothing and sends nothing anywhere.
# Usage:  bash scripts/quickscan.sh [project-dir]
#
# Prints one finding per line:  SEVERITY|ID|location|message
# Secrets are always masked to 4 characters. Results are leads to check, not verdicts.
# The full Security Audit skill runs about 30 checks, verifies each lead, and writes a report.

set -u
ROOT="${1:-.}"
cd "$ROOT" || { echo "INFO|SCAN|$ROOT|cannot open directory"; exit 1; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  git ls-files > "$TMP/all"
else
  find . -type f -not -path './node_modules/*' -not -path './.git/*' -not -path './.next/*' -not -path './dist/*' | sed 's|^\./||' > "$TMP/all"
fi
grep -vE '(^|/)(node_modules|\.next|dist|build|vendor)/|\.(png|jpe?g|gif|svg|ico|webp|woff2?|ttf|pdf|zip|map|min\.js)$|(package-lock\.json|pnpm-lock\.yaml|yarn\.lock)$' "$TMP/all" > "$TMP/code"

emit() { printf '%s|%s|%s|%s\n' "$1" "$2" "$3" "$4"; }

echo "# quick security scan: $(pwd)"

# 1. Credentials in code
SECRET_RE='(sk_live_[0-9a-zA-Z]{10,}|AKIA[0-9A-Z]{16}|ghp_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|xox[bp]-[0-9A-Za-z-]{10,}|AIza[0-9A-Za-z_-]{35}|-----BEGIN [A-Z ]*PRIVATE KEY|sk-ant-[A-Za-z0-9_-]{20,})'
if [ -s "$TMP/code" ]; then
  tr '\n' '\0' < "$TMP/code" | xargs -0 grep -HnoIE "$SECRET_RE" 2>/dev/null \
    | grep -vE '\.(example|sample|template)' | head -10 | while IFS= read -r l; do
      f="$(printf '%s' "$l" | cut -d: -f1,2)"; v="$(printf '%s' "$l" | cut -d: -f3-)"
      emit CRITICAL SECRET_IN_CODE "$f" "looks like a live credential (starts with $(printf '%s' "$v" | cut -c1-4)...) - rotate it, then remove it"
    done
fi

# 2. Environment files in the project
grep -E '(^|/)\.env($|\.)' "$TMP/all" | grep -vE '\.(example|sample|template|dist)$' | while IFS= read -r f; do
  emit CRITICAL ENV_TRACKED "$f" "environment file is part of the project; it must be git-ignored and never committed"
done

# 3. Secrets exposed to the browser
if [ -s "$TMP/code" ]; then
  tr '\n' '\0' < "$TMP/code" | xargs -0 grep -HnIE '(NEXT_PUBLIC|VITE|REACT_APP|EXPO_PUBLIC)_[A-Z0-9_]*(SECRET|PRIVATE|SERVICE_ROLE|PASSWORD)' 2>/dev/null \
    | head -10 | while IFS= read -r l; do
      emit CRITICAL PUBLIC_SECRET "$(printf '%s' "$l" | cut -d: -f1,2)" "a variable that ships to every visitor's browser is named like a secret"
    done
fi

# 4. Endpoints with no authentication code
# Endpoint files: Next.js route handlers and pages/api, files in routes/controllers/handlers folders, top-level api/ functions.
# Helpers, libraries, workers and tests are not endpoints.
grep -E '(^|/)(route\.(ts|js|tsx|jsx)|pages/api/.*\.(ts|js)|api/[^/]+\.(ts|js|py)|server/(api|routes)/.*\.(ts|js)|(routes?|controllers?|handlers?|endpoints?)/[^/]+\.(ts|js|py|rb|go|php))$' "$TMP/code" \
  | grep -vE '(^|/)(node_modules|\.next|lib|libs|utils?|helpers?|workers?|jobs?|tests?|__tests__|fixtures?)/|\.(test|spec)\.|(^|/)(index|types?|schemas?|constants?)\.(ts|js)$' > "$TMP/routes" || true
echo "INFO|ROUTES|-|$(wc -l < "$TMP/routes" | tr -d ' ') endpoint files found"
NOAUTH=0
while IFS= read -r f; do
  [ -z "$f" ] && continue
  if ! grep -qiE 'auth|secret|x-api-|session|getUser|currentUser|verify|jwt|bearer|clerk|token|apikey|authorization|middleware|role' "$f" 2>/dev/null; then
    NOAUTH=$((NOAUTH+1))
    [ "$NOAUTH" -le 8 ] && emit HIGH ROUTE_NO_AUTH_SIGNAL "$f" "no authentication code found in this endpoint; check whether it should be public"
  fi
done < "$TMP/routes"
[ "$NOAUTH" -gt 8 ] && emit HIGH ROUTE_NO_AUTH_SIGNAL "(more)" "$((NOAUTH-8)) more endpoint files without an auth signal not shown ($NOAUTH in total)"

# 5. Dependency vulnerabilities (needs the network; sends package names to the npm registry)
if [ -f package.json ] && command -v npm >/dev/null 2>&1 && command -v node >/dev/null 2>&1; then
  npm audit --omit=dev --json 2>/dev/null | node -e '
    let d="";process.stdin.on("data",c=>d+=c).on("end",()=>{try{
      const v=JSON.parse(d).metadata.vulnerabilities, s=k=>v[k]||0;
      if(s("critical")||s("high"))console.log("HIGH|NPM_AUDIT|package.json|"+s("critical")+" critical and "+s("high")+" high vulnerabilities in production dependencies");
      else console.log("INFO|NPM_AUDIT|package.json|no critical or high vulnerabilities found");
    }catch(e){console.log("INFO|NPM_AUDIT|package.json|could not run npm audit")}})'
fi

# 6. Wide-open database rules
if [ -s "$TMP/code" ]; then
  tr '\n' '\0' < "$TMP/code" | xargs -0 grep -HnIE 'allow (read|write|read, write)[^;]*:[[:space:]]*if[[:space:]]+true|using[[:space:]]*\([[:space:]]*true[[:space:]]*\)' 2>/dev/null \
    | head -5 | while IFS= read -r l; do
      emit CRITICAL OPEN_DB_RULE "$(printf '%s' "$l" | cut -d: -f1,2)" "database rule that lets everyone in"
    done
fi

echo "# end of quick scan (6 checks)"
