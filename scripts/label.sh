#!/bin/bash
# =============================================================================
# label.sh - Larry Email Janitor - Stage 3
#
# Reads approved.json (written by Larry in Stage 2),
# applies the review-for-delete label via gog, logs results, updates metadata.
#
# WILL NOT RUN unless approved.json has "approved": true at top level.
#
# Usage:
#   bash scripts/label.sh
# =============================================================================

set -euo pipefail

# ---------------------------------------------------------------------------
# Paths
# ---------------------------------------------------------------------------
SCRIPT_DIR="/home/thesa/.openclaw/workspace/larry-the-email-janitor/scripts"
OUTPUT_DIR="/home/thesa/.openclaw/workspace/larry-the-email-janitor/output"
WORKSPACE="/home/thesa/.openclaw/workspace/larry-the-email-janitor"
METADATA_DIR="${WORKSPACE}/metadata"
LOG_DIR="${OUTPUT_DIR}/logs"
EVALUATED_LOG="${METADATA_DIR}/evaluated_emails.log"
LAST_DATE_FILE="${METADATA_DIR}/last_processed_email.txt"
APPROVED_FILE="${WORKSPACE}/approved.json"

ACCOUNT="bikefoolery@gmail.com"
REVIEW_LABEL_ID="Label_2751606050804256082"
GOG="/usr/local/bin/gog"

# ---------------------------------------------------------------------------
# Setup
# ---------------------------------------------------------------------------
mkdir -p "${METADATA_DIR}" "${OUTPUT_DIR}" "${LOG_DIR}"
touch "${EVALUATED_LOG}"

LABEL_LOG="${LOG_DIR}/label_$(date +%Y-%m-%d_%H-%M-%S).log"
CSV_FILE="${LOG_DIR}/results_$(date +%Y-%m-%d_%H-%M-%S).csv"

log() { echo "[$(date -u +'%Y-%m-%d %H:%M:%SZ')] $*" | tee -a "${LABEL_LOG}"; }

log "=== label.sh started ==="

# ---------------------------------------------------------------------------
# Auth
# ---------------------------------------------------------------------------
if [[ -f "${HOME}/.openclaw/.env" ]]; then
    set -a; source "${HOME}/.openclaw/.env"; set +a
fi

if [[ -z "${GOG_KEYRING_PASSWORD:-}" ]]; then
    log "ERROR: GOG_KEYRING_PASSWORD not set."
    exit 1
fi

AUTH_CHECK=$(${GOG} auth list 2>&1 || true)
if ! echo "${AUTH_CHECK}" | grep -q "oauth"; then
    log "ERROR: gog auth check failed:"
    log "${AUTH_CHECK}"
    exit 1
fi
log "Auth OK"

# ---------------------------------------------------------------------------
# Sanitize approved.json — fix structural errors, invalid escapes, bare arrays,
# mismatched brackets, malformed IDs, and recompute summary counts
# ---------------------------------------------------------------------------
SANITIZE_RESULT=$(python3 "${SCRIPT_DIR}/sanitize_json.py" "${APPROVED_FILE}" 2>&1 || true)
if [[ "${SANITIZE_RESULT}" == ERROR* ]]; then
    log "${SANITIZE_RESULT}"
    exit 1
fi
log "Sanitize: ${SANITIZE_RESULT}"

# ---------------------------------------------------------------------------
# Validate approved.json
# ---------------------------------------------------------------------------
if [[ ! -f "${APPROVED_FILE}" ]]; then
    log "ERROR: approved.json not found at ${APPROVED_FILE}"
    log "Larry must write approved.json before running label.sh"
    exit 1
fi

VALIDATION=$(python3 - "${APPROVED_FILE}" << 'PYEOF'
import sys, json

try:
    with open(sys.argv[1]) as f:
        data = json.load(f)
except json.JSONDecodeError as e:
    print(f"ERROR: approved.json is not valid JSON: {e}")
    sys.exit(0)

if not isinstance(data, dict):
    print("ERROR: approved.json must be a JSON object at top level")
    sys.exit(0)

if not data.get("approved"):
    print('ERROR: approved.json does not have "approved": true — Larry has not signed off')
    sys.exit(0)

emails = data.get("emails", [])
if not emails:
    print("ERROR: approved.json has no emails array or it is empty")
    sys.exit(0)

to_label = [e for e in emails if e.get("disposition") == "review-for-delete"]
#to_label = [e for e in emails if e.get("disposition") in ("review-for-delete", "review", "label")]
to_keep  = [e for e in emails if e.get("disposition") == "keep"]

print(f"OK total={len(emails)} label={len(to_label)} keep={len(to_keep)}")
PYEOF
)

log "DEBUG: validation raw result: '${VALIDATION}'"

if [[ "${VALIDATION}" == ERROR* ]]; then
    log "${VALIDATION}"
    exit 1
fi

log "approved.json validation: ${VALIDATION}"

# ---------------------------------------------------------------------------
# Parse approved.json into bash arrays
# ---------------------------------------------------------------------------
PARSE_OUTPUT=$(python3 - "${APPROVED_FILE}" << 'PYEOF'
import sys, json

with open(sys.argv[1]) as f:
    data = json.load(f)

emails = data.get("emails", [])
to_label = [e for e in emails if e.get("disposition") == "review-for-delete"]
#to_label = [e for e in emails if e.get("disposition") in ("review-for-delete", "review", "label")]
to_keep  = [e for e in emails if e.get("disposition") == "keep"]

# Print IDs for labeling — one per line with prefix
for e in to_label:
    print(f"LABEL\t{e['id']}\t{e.get('sender','')}\t{e.get('subject','')}\t{e.get('date','')}\t{e.get('method','')}\t{e.get('reason','')}")
for e in to_keep:
    print(f"KEEP\t{e['id']}\t{e.get('sender','')}\t{e.get('subject','')}\t{e.get('date','')}\t{e.get('method','')}\t{e.get('reason','')}")
PYEOF
)

TO_LABEL_IDS=()
declare -A SENDER_MAP
declare -A SUBJECT_MAP
declare -A DATE_MAP
declare -A METHOD_MAP
declare -A REASON_MAP
ALL_IDS=()
declare -A DISPOSITION_MAP

while IFS=$'\t' read -r action id sender subject date method reason; do
    ALL_IDS+=("${id}")
    SENDER_MAP["${id}"]="${sender}"
    SUBJECT_MAP["${id}"]="${subject}"
    DATE_MAP["${id}"]="${date}"
    METHOD_MAP["${id}"]="${method}"
    REASON_MAP["${id}"]="${reason}"
    if [[ "${action}" == "LABEL" ]]; then
        TO_LABEL_IDS+=("${id}")
        DISPOSITION_MAP["${id}"]="review-for-delete"
    else
        DISPOSITION_MAP["${id}"]="keep"
    fi
done <<< "${PARSE_OUTPUT}"

log "To label: ${#TO_LABEL_IDS[@]}  |  To keep: $(( ${#ALL_IDS[@]} - ${#TO_LABEL_IDS[@]} ))"

# ---------------------------------------------------------------------------
# Apply labels — one thread at a time via: gog gmail thread modify <id> --add <labelId>
# ---------------------------------------------------------------------------
LABEL_FAIL_IDS=()

if [[ ${#TO_LABEL_IDS[@]} -gt 0 ]]; then
    log "Applying label ${REVIEW_LABEL_ID} to ${#TO_LABEL_IDS[@]} threads..."

    for thread_id in "${TO_LABEL_IDS[@]}"; do
        result=$(${GOG} gmail thread modify "${thread_id}" \
            --add "${REVIEW_LABEL_ID}" 2>&1 || true)
        log "  ${thread_id}: ${result}"
        # Flag anything that looks like an error
        if echo "${result}" | grep -qiE "error|failed|invalid|not found"; then
            log "WARNING: possible failure for ${thread_id}"
            LABEL_FAIL_IDS+=("${thread_id}")
        fi
    done

    if [[ ${#LABEL_FAIL_IDS[@]} -eq 0 ]]; then
        log "All labels applied successfully."
    else
        log "WARNING: ${#LABEL_FAIL_IDS[@]} threads may have failed:"
        for id in "${LABEL_FAIL_IDS[@]}"; do
            log "  - ${id}"
        done
    fi
else
    log "No threads to label this batch."
fi

# ---------------------------------------------------------------------------
# Write CSV results log
# ---------------------------------------------------------------------------
echo "message_id,sender,subject,date,disposition,method,reason,label_applied" \
    > "${CSV_FILE}"

for id in "${ALL_IDS[@]}"; do
    disposition="${DISPOSITION_MAP[${id}]}"
    label_applied="n/a"
    if [[ "${disposition}" == "review-for-delete" ]]; then
        label_applied="ok"
        for fid in "${LABEL_FAIL_IDS[@]:-}"; do
            [[ "${fid}" == "${id}" ]] && { label_applied="FAILED"; break; }
        done
    fi

    safe_sender=$(echo  "${SENDER_MAP[${id}]}"  | tr ',' ';' | tr '\t' ' ')
    safe_subject=$(echo "${SUBJECT_MAP[${id}]}" | tr ',' ';' | tr '\t' ' ')
    safe_reason=$(echo  "${REASON_MAP[${id}]}"  | tr ',' ';' | tr '\t' ' ')

    echo "${id},${safe_sender},${safe_subject},${DATE_MAP[${id}]},${disposition},${METHOD_MAP[${id}]},${safe_reason},${label_applied}" \
        >> "${CSV_FILE}"
done

log "CSV written: ${CSV_FILE}"

# ---------------------------------------------------------------------------
# Mark all IDs as evaluated (even kept ones — don't re-evaluate next run)
# ---------------------------------------------------------------------------
for id in "${ALL_IDS[@]}"; do
    if ! grep -qxF "${id}" "${EVALUATED_LOG}" 2>/dev/null; then
        echo "${id}" >> "${EVALUATED_LOG}"
    fi
done

log "Updated evaluated_emails.log (+${#ALL_IDS[@]} entries)"

# ---------------------------------------------------------------------------
# Update last_processed_email.txt with EARLIEST email date seen in this batch.
# This tells fetch.sh where to resume — it walks backwards through time.
# Format: YYYY/MM/DD (slashes required by Gmail search API)
# ---------------------------------------------------------------------------
EARLIEST_DATE=$(python3 - "${APPROVED_FILE}" << 'PYEOF'
import sys, json
from datetime import datetime

try:
    with open(sys.argv[1]) as f:
        data = json.load(f)
except Exception as e:
    sys.stderr.write("ERROR loading approved.json: " + str(e) + "\n")
    sys.exit(0)

emails = data.get("emails", [])
dates = []
for e in emails:
    raw = e.get("date", "")
    # dates from fetch.sh are YYYY-MM-DD — split on - or /
    parts = raw[:10].replace("/", "-").split("-")
    if len(parts) == 3:
        try:
            dates.append(datetime(int(parts[0]), int(parts[1]), int(parts[2])))
        except (ValueError, TypeError):
            pass

if dates:
    earliest = min(dates)
    print(earliest.strftime("%Y/%m/%d"))
else:
    sys.stderr.write("WARNING: no parseable dates in " + str(len(emails)) + " emails\n")
    fallback = data.get("batch_cutoff", "").replace("-", "/")
    if fallback:
        print(fallback)
PYEOF
)


if [[ -n "${EARLIEST_DATE}" ]]; then
    echo "${EARLIEST_DATE}" > "${LAST_DATE_FILE}"
    log "Updated last_processed_email.txt: ${EARLIEST_DATE} (earliest email in batch)"
else
    date +%Y/%m/%d > "${LAST_DATE_FILE}"
    log "WARNING: Could not determine earliest date — wrote today as fallback"
fi


# ---------------------------------------------------------------------------
# Post-label summary (recomputed from CSV for verification)
# ---------------------------------------------------------------------------
if [[ -f "${CSV_FILE}" ]]; then
    CSV_LABELED=$(tail -n +2 "${CSV_FILE}" | awk -F',' '$5=="review-for-delete"' | wc -l | tr -d ' ')
    CSV_KEPT=$(tail -n +2 "${CSV_FILE}"    | awk -F',' '$5=="keep"'              | wc -l | tr -d ' ')
    CSV_FAILED=$(tail -n +2 "${CSV_FILE}"  | awk -F',' '$8=="FAILED"'            | wc -l | tr -d ' ')
    log "Post-label recount — labeled: ${CSV_LABELED}, kept: ${CSV_KEPT}, label_failures: ${CSV_FAILED}"
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
#FAIL_COUNT=${#LABEL_FAIL_IDS[@]:-}
#FAIL_COUNT=$(( ${#LABEL_FAIL_IDS[@]:-0} ))
FAIL_COUNT=$(( ${#LABEL_FAIL_IDS[@]} ))
log "=== label.sh complete ==="
log "  Total evaluated:      ${#ALL_IDS[@]}"
log "  Labeled:              ${#TO_LABEL_IDS[@]}"
log "  Kept:                 $(( ${#ALL_IDS[@]} - ${#TO_LABEL_IDS[@]} ))"
log "  Label failures:       ${FAIL_COUNT:-0}"
log "  CSV:                  ${CSV_FILE}"
log "  Log:                  ${LABEL_LOG}"

# Exit non-zero if there were failures so Larry notices
if [[ ${FAIL_COUNT} -gt 0 ]]; then
    exit 2
fi
