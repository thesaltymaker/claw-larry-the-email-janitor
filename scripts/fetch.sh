#!/bin/bash
# =============================================================================
# fetch.sh - Larry Email Janitor - Stage 1
#
# Retrieves emails from Gmail, applies hard pre-filter rules, writes
# output/pending_review.json for Larry to review in Stage 2.
#
# Usage:
#   bash scripts/fetch.sh
#   bash scripts/fetch.sh --cutoff 2025/06/01   (override cutoff, YYYY/MM/DD)
#   bash scripts/fetch.sh --batch-size 25
#
# Does NOT apply any labels. Read-only from Gmail.
# =============================================================================

set -euo pipefail

SCRIPT_DIR="/home/thesa/.openclaw/workspace/larry-the-email-janitor/scripts"
OUTPUT_DIR="/home/thesa/.openclaw/workspace/larry-the-email-janitor/output"
WORKSPACE="/home/thesa/.openclaw/workspace/larry-the-email-janitor"
METADATA_DIR="${WORKSPACE}/metadata"
LOG_DIR="${OUTPUT_DIR}/logs"
EVALUATED_LOG="${METADATA_DIR}/evaluated_emails.log"
LAST_DATE_FILE="${METADATA_DIR}/last_processed_email.txt"
PENDING_FILE="${WORKSPACE}/pending_review.json"

ACCOUNT="bikefoolery@gmail.com"
GOG="/usr/local/bin/gog"
BATCH_SIZE=50
CUTOFF_OVERRIDE=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --cutoff)     CUTOFF_OVERRIDE="$2"; shift 2 ;;
        --batch-size) BATCH_SIZE="$2";      shift 2 ;;
        *) echo "Unknown arg: $1" >&2; exit 1 ;;
    esac
done

mkdir -p "${METADATA_DIR}" "${OUTPUT_DIR}" "${LOG_DIR}"
touch "${EVALUATED_LOG}"

FETCH_LOG="${LOG_DIR}/fetch_$(date +%Y-%m-%d_%H-%M-%S).log"
log() { echo "[$(date -u +'%Y-%m-%d %H:%M:%SZ')] $*" | tee -a "${FETCH_LOG}"; }

if [[ -f "${HOME}/.openclaw/.env" ]]; then
    set -a; source "${HOME}/.openclaw/.env"; set +a
fi

if [[ -z "${GOG_KEYRING_PASSWORD:-}" ]]; then
    log "ERROR: GOG_KEYRING_PASSWORD not set. Source ~/.openclaw/.env first."
    exit 1
fi

AUTH_CHECK=$(${GOG} auth list 2>&1 || true)
if ! echo "${AUTH_CHECK}" | grep -q "oauth"; then
    log "ERROR: gog auth check failed:"
    log "${AUTH_CHECK}"
    log "Stopping. Report to Salty."
    exit 1
fi
log "Auth OK: ${AUTH_CHECK}"

if [[ -n "${CUTOFF_OVERRIDE}" ]]; then
    CUTOFF_DATE="${CUTOFF_OVERRIDE}"
    log "Using override cutoff: ${CUTOFF_DATE}"
elif [[ -f "${LAST_DATE_FILE}" ]]; then
    CUTOFF_DATE=$(cat "${LAST_DATE_FILE}")
    log "Using last_processed_email: ${CUTOFF_DATE}"
else
    CUTOFF_DATE=$(date -d "6 months ago" +%Y/%m/%d 2>/dev/null \
                  || date -v-6m +%Y/%m/%d)
    log "No last_processed_email.txt found. Using 6 months ago: ${CUTOFF_DATE}"
fi

# Normalise YYYY-MM-DD -> YYYY/MM/DD  (Gmail API requires slashes, no dashes)
CUTOFF_DATE="${CUTOFF_DATE//-//}"
log "Cutoff date (normalised): ${CUTOFF_DATE}"

log "Searching Gmail: before:${CUTOFF_DATE} --max ${BATCH_SIZE}"

RAW=$(${GOG} gmail search -a "${ACCOUNT}" \
    " before:${CUTOFF_DATE}" --max ${BATCH_SIZE} 2>&1 || true)

if [[ -z "${RAW}" ]]; then
    log "No results from Gmail search."
    echo "[]" > "${PENDING_FILE}"
    log "Wrote empty pending_review.json"
    exit 0
fi

TMPFILE=$(mktemp)
trap 'rm -f "${TMPFILE}"' EXIT
echo "${RAW}" > "${TMPFILE}"

EMAILS_JSON=$(python3 - "${TMPFILE}" "${EVALUATED_LOG}" "${BATCH_SIZE}" << 'PYEOF'
import sys, json, re

raw_file   = sys.argv[1]
eval_log   = sys.argv[2]
batch_size = int(sys.argv[3])

try:
    with open(eval_log) as f:
        seen = set(line.strip() for line in f if line.strip())
except FileNotFoundError:
    seen = set()

emails = []
with open(raw_file) as f:
    for line in f:
        line = line.rstrip()
        if not line or line.startswith('#') or line.startswith('ID '):
            continue
        parts = line.split()
        if len(parts) < 2:
            continue
        msg_id = parts[0]
        if not re.match(r'^[0-9a-f]{16}$', msg_id):
            continue
        if msg_id in seen:
            continue

        date_str = parts[1] if len(parts) > 1 else ""

        sender = ""
        m = re.search(r'<([^>]+@[^>]+)>', line)
        if m:
            sender = m.group(1)

        labels = ""
        m = re.search(r'\s([A-Z_]+(,[A-Z_]+)+)\s', line)
        if m:
            labels = m.group(1)

        subject = ""
        m = re.search(r'>\s+(.+?)\s+[A-Z_]+(?:,[A-Z_]+)+\s', line)
        if m:
            subject = m.group(1).strip()

        emails.append({
            "id":      msg_id,
            "date":    date_str,
            "sender":  sender,
            "subject": subject,
            "labels":  labels,
        })

        if len(emails) >= batch_size:
            break

print(json.dumps(emails))
PYEOF
)

EMAIL_COUNT=$(echo "${EMAILS_JSON}" | python3 -c "import sys,json; print(len(json.load(sys.stdin)))")
log "Parsed ${EMAIL_COUNT} new emails to evaluate"

if [[ "${EMAIL_COUNT}" == "0" ]]; then
    log "All emails in range already evaluated."
    echo "[]" > "${PENDING_FILE}"
    exit 0
fi

log "Processing emails (metadata fetch + pre-filter + body fetch if needed)..."

python3 - "${EMAILS_JSON}" "${PENDING_FILE}" "${FETCH_LOG}" "${ACCOUNT}" "${GOG}" << 'PYEOF'
import sys, json, subprocess, re, os, datetime

emails_json  = sys.argv[1]
pending_file = sys.argv[2]
fetch_log    = sys.argv[3]
account      = sys.argv[4]
gog          = sys.argv[5]

emails = json.loads(emails_json)
env    = os.environ.copy()

def log(msg):
    ts   = datetime.datetime.utcnow().strftime('%Y-%m-%dT%H:%M:%SZ')
    line = f"[{ts}] {msg}"
    print(line, flush=True)
    with open(fetch_log, 'a') as f:
        f.write(line + "\n")

def strip_html(text):
    # Remove style/script block contents entirely before stripping tags
    text = re.sub(r'<style[^>]*>.*?</style>', ' ', text, flags=re.DOTALL | re.IGNORECASE)
    text = re.sub(r'<script[^>]*>.*?</script>', ' ', text, flags=re.DOTALL | re.IGNORECASE)
    text = re.sub(r'<[^>]+>', ' ', text)
    text = re.sub(r'&nbsp;',  ' ', text)
    text = re.sub(r'&amp;',   '&', text)
    text = re.sub(r'&lt;',    '<', text)
    text = re.sub(r'&gt;',    '>', text)
    text = re.sub(r'[ \t]+',  ' ', text)
    lines = [l.strip() for l in text.splitlines()]
    lines = [l for l in lines if l]
    return '\n'.join(lines)

def decode_rfc2047(text):
    # RFC 2047 (MIME encoded-words): email subjects may arrive as
    #   =?utf-8?B?base64data?=  or  =?iso-8859-1?Q?quoted=5Fprintable?=
    # Python's email.header.make_header(decode_header()) handles all variants
    # correctly including mixed plain+encoded parts and adjacent encoded words.
    # Must be called BEFORE normalize_text so we work with decoded Unicode.
    if not text or '=?' not in text:
        return text
    from email.header import decode_header, make_header
    from email.errors import HeaderParseError
    try:
        return str(make_header(decode_header(text)))
    except (HeaderParseError, Exception):
        return text  # if decode fails, return original unchanged


def normalize_text(text):
    # Normalize special chars in email fields to safe equivalents.
    # Prevents LLM JSON output errors from smart quotes, invalid escapes, etc.
    # RFC 2047 decoding is done first (decode_rfc2047), then this cleans Unicode.
    if not text:
        return text
    # Smart quotes -> straight ASCII (most important: prevents \" confusion in LLM output)
    text = text.replace('\u2018', "'").replace('\u2019', "'")
    text = text.replace('\u201c', '"').replace('\u201d', '"')
    # Em/en dashes -> hyphen
    text = text.replace('\u2014', '-').replace('\u2013', '-')
    # Strip (R) (C) TM
    text = text.replace('\u00ae', '').replace('\u00a9', '').replace('\u2122', '')
    # Bullets -> hyphen
    text = text.replace('\u2022', '-').replace('\u2023', '-').replace('\u25e6', '-')
    # Ellipsis, non-breaking space, angle quotes
    text = text.replace('\u2026', '...')
    text = text.replace('\u00a0', ' ')
    text = text.replace('\u00ab', '').replace('\u00bb', '')
    # Invisible filler chars used by email marketers for preheader padding
    text = re.sub(r'[\u034f\u200b\u200c\u200d\u2060\ufeff]', '', text)
    # Arrow block
    text = re.sub(r'[\u2190-\u21ff]', '', text)
    # Strip emojis and pictographs
    cleaned = []
    for ch in text:
        cp = ord(ch)
        if cp >= 0x1F000: continue
        if 0x2600 <= cp <= 0x27BF: continue
        if 0xFE00 <= cp <= 0xFE0F: continue
        cleaned.append(ch)
    text = ''.join(cleaned)
    # Collapse spaces left by removals
    text = re.sub(r'  +', ' ', text)
    return text.strip()

def get_metadata(msg_id):
    try:
        r = subprocess.run(
            [gog, 'gmail', 'get', '-a', account, msg_id,
             '--format', 'metadata', '--json'],
            capture_output=True, text=True, timeout=30, env=env
        )
        return json.loads(r.stdout)
    except Exception as e:
        log(f"    WARNING: metadata fetch failed for {msg_id}: {e}")
        return {}

def get_full_message(msg_id):
    try:
        r = subprocess.run(
            [gog, 'gmail', 'get', '-a', account, msg_id],
            capture_output=True, text=True, timeout=30, env=env
        )
        return r.stdout
    except Exception:
        return ""

def parse_full_message(raw):
    lines      = raw.splitlines()
    headers    = {}
    body_lines = []
    in_body    = False
    for line in lines:
        if not in_body and line == '':
            in_body = True
            continue
        if not in_body:
            parts = line.split('\t', 1)
            if len(parts) == 2:
                headers[parts[0].strip()] = parts[1].strip()
        else:
            body_lines.append(line)
    body_plain = strip_html('\n'.join(body_lines))[:2000]
    return headers, body_plain

def has_real_attachment(payload):
    if not payload:
        return False
    filename = payload.get('filename', '')
    disposition = ''
    for hdr in payload.get('headers', []):
        if hdr.get('name', '').lower() == 'content-disposition':
            disposition = hdr.get('value', '').lower()
    if filename and 'attachment' in disposition:
        return True
    for part in payload.get('parts', []):
        if has_real_attachment(part):
            return True
    return False


def hard_pre_filter(subject, sender, labels, has_attachment=False):
    """
    Returns (decision, reason).  decision: 'keep' | 'label' | 'pending'

    KEEP rules (first match wins):
      1.  has real file attachment (filename + Content-Disposition: attachment)
      2.  CATEGORY_PERSONAL label
      3.  Known personal sender (thesaltymaker@gmail.com)
      4.  Google security sender
      5.  SMS / carrier gateway sender
      6.  Ride receipt subject
      7.  Order / purchase in subject
      8.  Receipt / invoice / bill subject
      9.  'confirm' keyword anywhere in subject
     10.  'reservation' or 'booking' anywhere in subject
     11.  Shipping / delivery / tracking in subject

    LABEL rules:
     12.  Meetup sender domain
     13.  Meetup event subject pattern
     14.  SoundCloud sender domain
     15.  Promotional subject keywords

    PENDING: everything else
    """
    s = subject.lower()
    f = sender.lower()
    l = labels.upper()

    if has_attachment:
        return 'keep', 'has file attachment'

    if 'CATEGORY_PERSONAL' in l:
        return 'keep', 'personal category label'

    if 'thesaltymaker@gmail.com' in f:
        return 'keep', 'personal sender'

    if 'accounts.google.com' in f:
        return 'keep', 'google security sender'

    if re.search(r'@(txt\.|vzwpix\.|vtext\.|tmomail\.|messaging\.|mms\.|msg\.|sms\.)', f):
        return 'keep', 'SMS carrier gateway sender'

    if re.match(r'^your ride (with|on) ', s):
        return 'keep', 'ride receipt'

    if re.search(r'order\s*(#|no\.?|number|confirmation)|your order|your purchase', s):
        return 'keep', 'order in subject'

    if re.match(r'^(receipt|invoice|your bill|payment confirmation|billing statement)', s):
        return 'keep', 'receipt or invoice subject'

    if re.search(r'\bconfirm(ation|ed|ing)?\b', s):
        return 'keep', 'confirmation keyword in subject'

    if re.search(r'\b(reservation|booking)\b', s):
        return 'keep', 'reservation/booking in subject'

    if re.search(r'\b(shipped|shipment|tracking|your package|out for delivery|delivered)\b', s):
        return 'keep', 'shipping/delivery in subject'

    if 'meetup.com' in f:
        return 'label', 'meetup sender domain'

    if re.match(r'^(just scheduled|tomorrow: join)', s):
        return 'label', 'meetup event subject'

    if 'soundcloud.com' in f:
        return 'label', 'soundcloud sender domain'

    if re.search(r'%\s*off|secret sale|last chance[^a-z]|shop now[^a-z]', s):
        return 'label', 'promotional subject'

    return 'pending', None


results = []

for email in emails:
    msg_id  = email['id']
    subject = email.get('subject', '')
    sender  = email.get('sender', '')
    labels  = email.get('labels', '')
    date    = email.get('date', '')

    log(f"  [{msg_id}] {sender} | {subject[:70]}")

    # Step 1: cheap metadata fetch
    attachment = False
    meta = get_metadata(msg_id)
    if meta:
        payload = meta.get('message', {}).get('payload', {})
        attachment = has_real_attachment(payload)
        hdrs = meta.get('headers', {})
        if hdrs.get('subject'):
            subject = normalize_text(decode_rfc2047(hdrs['subject']))
        if hdrs.get('from') and not sender:
            m = re.search(r'<([^>]+@[^>]+)>', hdrs['from'])
            if m:
                sender = m.group(1)
        log(f"    has_attachment: {attachment}")

    # Step 2: pre-filter
    decision, reason = hard_pre_filter(subject, sender, labels, has_attachment=attachment)

    # Step 3: full body fetch if still pending
    body_snippet = ""
    if decision == 'pending':
        log(f"    => pending, fetching full body...")
        raw = get_full_message(msg_id)
        if raw:
            full_headers, body_snippet = parse_full_message(raw)
            if full_headers.get('subject'):
                subject = normalize_text(decode_rfc2047(full_headers['subject']))
            if full_headers.get('from'):
                m = re.search(r'<([^>]+@[^>]+)>', full_headers['from'])
                if m:
                    sender = m.group(1)
            decision, reason = hard_pre_filter(subject, sender, labels, has_attachment=attachment)
            if decision == 'pending':
                if re.search(r'order\s*(#|no\.?|number)\s*:?\s*[A-Z0-9\-]{4,}',
                              body_snippet, re.IGNORECASE):
                    decision = 'keep'
                    reason   = 'order number found in body'
                    log(f"    => KEEP (order number in body)")
                elif re.search(r'(confirmation|booking|reservation)\s*(#|no\.?|code)?\s*:?\s*[A-Z0-9\-]{4,}',
                                body_snippet, re.IGNORECASE):
                    decision = 'keep'
                    reason   = 'confirmation/booking number found in body'
                    log(f"    => KEEP (confirmation number in body)")
                else:
                    log(f"    => pending (Larry evaluates)")
            else:
                log(f"    => {decision} ({reason}) [re-evaluated after full fetch]")
        else:
            log(f"    => WARNING: empty body response, leaving as pending")
    else:
        log(f"    => {decision} ({reason})")

    results.append({
        "id":                msg_id,
        "date":              date,
        "sender":            sender,
        "subject":           subject,
        "labels":            labels,
        "has_attachment":    attachment,
        "body_snippet":      body_snippet,
        "pre_filter":        decision,
        "pre_filter_reason": reason,
        "pre_filter_locked": decision != "pending",
    })

with open(pending_file, 'w') as f:
    json.dump(results, f, indent=2)

log(f"Wrote {len(results)} emails to {pending_file}")
PYEOF

log "=== fetch.sh complete ==="
log "Output: ${PENDING_FILE}"
