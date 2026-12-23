#!/bin/bash
# Runs gitstrip-scan and reports the result to GitHub (used by action.yml).
set -uo pipefail

case "$FAIL_ON" in caution|high|critical) ;; *) echo "::error::fail-on must be caution, high or critical."; exit 2 ;; esac

ARGS=("$SCAN_PATH" --json --no-record --fail-on "$FAIL_ON")
while IFS= read -r line; do
    line="${line#"${line%%[![:space:]]*}"}"; line="${line%"${line##*[![:space:]]}"}"
    [[ -n "$line" ]] && ARGS+=(--skip "$line")
done <<< "$SKIP"

REPORT="$RUNNER_TEMP/gitstrip-report.json"
"$SCANNER" "${ARGS[@]}" > "$REPORT"
STATUS=$?
echo "report=$REPORT" >> "$GITHUB_OUTPUT"
if (( STATUS > 1 )); then
    echo "::error::GitStrip could not scan $SCAN_PATH (exit status $STATUS)."
    exit "$STATUS"
fi

python3 "$GITHUB_ACTION_PATH/ci/report.py" "$REPORT" "$FAIL_ON" "$SCAN_PATH"
exit "$STATUS"
