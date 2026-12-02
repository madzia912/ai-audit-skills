#!/usr/bin/env bash
# Quick infrastructure scan by Magdalena Furman, magdalenafurman.com
# Read-only. Changes nothing, runs no deploy and sends nothing anywhere.
# Usage:  bash scripts/quickscan.sh [project-dir]
# Prints:  SEVERITY|ID|location|message   (leads to check, not verdicts)
# A repository shows only part of the picture; backups, alerts and access live in provider consoles.
set -u
cd "${1:-.}" || { echo "INFO|SCAN|-|cannot open directory"; exit 1; }
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then git ls-files > "$TMP/all"
else find . -type f -not -path './node_modules/*' -not -path './.git/*' -not -path './.next/*' -not -path './dist/*' | sed 's|^\./||' > "$TMP/all"; fi
grep -E '\.(ts|tsx|js|jsx|mjs|py|go|java|rb|php|rs|cs)$' "$TMP/all" | grep -vE '(^|/)(node_modules|\.next|dist|build|vendor)/' > "$TMP/code" || true
emit() { printf '%s|%s|%s|%s\n' "$1" "$2" "$3" "$4"; }
echo "# quick infrastructure scan: $(pwd)"

# 1. Pipeline and tests
WF=$(grep -E '^\.github/workflows/.*\.ya?ml$|^\.gitlab-ci\.yml$|^\.circleci/config\.yml$' "$TMP/all" | tr '\n' ' ')
if [ -z "$WF" ]; then emit HIGH NO_CI "-" "no CI/CD configuration in the repo; deploys are manual or set up only in a hosting dashboard"
else
  # shellcheck disable=SC2086
  grep -qiE 'npm (run )?test|pnpm test|yarn test|pytest|go test|vitest|jest|playwright|cypress|cargo test|rspec|phpunit|mvn test|gradle test' $WF 2>/dev/null \
    || emit HIGH PIPELINE_NO_TESTS "-" "the pipeline runs no tests, so a broken change can reach production"
fi

# 2. Containers
for f in $(grep -E '(^|/)Dockerfile' "$TMP/all"); do
  grep -qE '^USER[[:space:]]+[^r]' "$f" 2>/dev/null || emit MEDIUM DOCKER_ROOT "$f" "container runs as root"
done

# 3. Environment files and variables
grep -E '(^|/)\.env($|\.)' "$TMP/all" | grep -vE '\.(example|sample|template|dist)$' | while IFS= read -r f; do emit HIGH ENV_IN_REPO "$f" "environment file is part of the project; it must be git-ignored"; done
if [ -s "$TMP/code" ] && ! grep -qE '(^|/)\.env\.(example|sample|template)$' "$TMP/all"; then
  N=$(tr '\n' '\0' < "$TMP/code" | xargs -0 grep -hoE 'process\.env\.[A-Z][A-Z0-9_]+|os\.environ' 2>/dev/null | sort -u | wc -l | tr -d ' ')
  [ "$N" -gt 2 ] && emit MEDIUM NO_ENV_EXAMPLE "-" "the code reads $N environment variables and there is no .env.example; missing variables in production are a classic cause of 'works locally'"
fi

# 4. Monitoring and health checks
if [ -s "$TMP/code" ]; then
  tr '\n' '\0' < "$TMP/code" | xargs -0 grep -lE 'Sentry|@sentry|Datadog|dd-trace|Honeycomb|OpenTelemetry|Bugsnag|Rollbar|newrelic|logtail|Axiom|LogRocket|prometheus' 2>/dev/null | head -1 | grep -q . \
    || emit HIGH NO_ERROR_TRACKING "-" "no error tracking library in the code; nobody is told when users hit errors (a service configured outside the code would not show here)"
  tr '\n' '\0' < "$TMP/code" | xargs -0 grep -lE '["/'"'"'](health|healthz|ready|livez|ping|status)["'"'"'/]' 2>/dev/null | head -1 | grep -q . \
    || emit MEDIUM NO_HEALTH_ENDPOINT "-" "no health endpoint; uptime checks have nothing to probe"
fi
echo "# end of quick scan (5 checks)"
