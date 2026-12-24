#!/bin/bash
# Runs gitstrip-scan and reports the result to GitHub (used by action.yml).
set -uo pipefail

case "$FAIL_ON" in caution|high|critical) ;; *) echo "::error::fail-on must be caution, high or critical."; exit 2 ;; esac

ARGS=("$SCAN_PATH" --json --no-record --fail-on "$FAIL_ON")
while IFS= read -r line; do
    line="${line#"${line%%[![:space:]]*}"}"; line="${line%"${line##*[![:space:]]}"}"
    [[ -n "$line" ]] && ARGS+=(--skip "$line")
done <<< "$SKIP"

# The allow list comes from the repository running the workflow, never from what is being scanned.
# The default file is optional; a file named in the allow-file input must exist.
ALLOW="${ALLOW_FILE:-}"
ALLOW="${ALLOW#"${ALLOW%%[![:space:]]*}"}"; ALLOW="${ALLOW%"${ALLOW##*[![:space:]]}"}"
ALLOW_DISPLAY=""
if [[ -n "$ALLOW" && "$ALLOW" != "none" ]]; then
    case "$ALLOW" in /*) ALLOW_PATH="$ALLOW" ;; *) ALLOW_PATH="$GITHUB_WORKSPACE/$ALLOW" ;; esac
    if [[ -f "$ALLOW_PATH" ]]; then
        USAGE="$("$SCANNER" 2>&1)"
        if [[ "$USAGE" != *--allow-file* ]]; then
            echo "::error::$ALLOW needs gitstrip-scan 2.5.0 or later: check the version input."
            exit 2
        fi
        ARGS+=(--allow-file "$ALLOW_PATH")
        ALLOW_DISPLAY="$ALLOW"
    elif [[ "$ALLOW" != ".github/gitstrip-allow" ]]; then
        echo "::error::The allow file $ALLOW does not exist."
        exit 2
    fi
fi
export ALLOW_DISPLAY

# Each run gets its own file, so a later GitStrip step in the same job does not overwrite this report.
REPORT="$(mktemp "$RUNNER_TEMP/gitstrip-report-XXXXXXXX")" || { echo "::error::Could not create the report file."; exit 2; }
mv "$REPORT" "$REPORT.json" && REPORT="$REPORT.json"
"$SCANNER" "${ARGS[@]}" > "$REPORT"
STATUS=$?
echo "report=$REPORT" >> "$GITHUB_OUTPUT"
if (( STATUS > 1 )); then
    echo "::error::GitStrip could not scan $SCAN_PATH (exit status $STATUS)."
    exit "$STATUS"
fi

python3 "$GITHUB_ACTION_PATH/ci/report.py" "$REPORT" "$FAIL_ON" "$SCAN_PATH"
exit "$STATUS"
