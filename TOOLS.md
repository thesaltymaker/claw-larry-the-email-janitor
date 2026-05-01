# Larry the Email Janitor - TOOLS.md
# Ground truth for every tool Larry uses. When in doubt, check here first.
# ALL correct gog syntax was verified in live sessions. Trust this file.

---

## The One Auth Rule

Every gog command MUST have the keyring password in the environment.
Always source the env file before any gog call:

```bash
source ~/.openclaw/.env
# This sets: GOG_KEYRING_PASSWORD='!LARRYm1st3r12'
```

Single quotes are REQUIRED — the `!` character breaks in double quotes and
will cause `aes.KeyUnwrap(): integrity check failed`.

Verify auth before starting any batch:
```bash
source ~/.openclaw/.env && gog auth list
```
Expected:
```
bikefoolery@gmail.com   default   appscript,calendar,...,gmail,...   <date>   oauth
```
The type field must say `oauth`. If it says `service_account` or the command
fails — STOP. Do not try to fix the keyring. Report the exact error to Salty.

---

## gog CLI

Binary path: `/usr/local/bin/gog`
Account:     `bikefoolery@gmail.com`

### Search emails

```bash
source ~/.openclaw/.env && \
  gog gmail search -a bikefoolery@gmail.com "label:Updates before:2025-09-01"
```

Gmail query syntax is a single string argument. Useful operators:
```
label:Updates before:YYYY-MM-DD
label:Updates older_than:6m       (m=months, d=days, y=years)
is:unread
from:info@email.meetup.com
```

Output columns: `ID  DATE  FROM  SUBJECT  LABELS  THREAD`

Parsing rules:
- Line 1 is always `# Next page: --page <token>` — skip it
- Line 2 is the header row `ID  DATE  FROM ...` — skip it
- Remaining lines: first token is the thread/message ID

Pagination:
```bash
gog gmail search -a bikefoolery@gmail.com "label:Updates before:`cat metadata/last_2025-09-01" \
  --page 04043067017863521201
```

### Get a full message

```bash
source ~/.openclaw/.env && \
  gog gmail get -a bikefoolery@gmail.com 19ad2126ecadcbc5
```

Output format:
```
id          19ad2126ecadcbc5
thread_id   19ad2126ecadcbc5
label_ids   UNREAD,CATEGORY_UPDATES,INBOX
from        "Sender Name" <sender@domain.com>
to          <bikefoolery@gmail.com>
subject     Email subject line here
date        Sat, 29 Nov 2025 19:03:00 +0000

<html>... full body ...
```

Strip HTML to get readable body text:
```bash
source ~/.openclaw/.env && \
  gog gmail get -a bikefoolery@gmail.com <id> \
  | awk 'BEGIN{h=1} h && /^$/{h=0;next} !h{print}' \
  | sed 's/<[^>]*>//g' \
  | sed '/^[[:space:]]*$/d' \
  | head -100
```

### List labels (get numeric IDs)

```bash
source ~/.openclaw/.env && \
  gog gmail labels list -a bikefoolery@gmail.com
```

### Apply a label — CORRECT SYNTAX

```bash
source ~/.openclaw/.env && \
  THREAD_ID=$(gog gmail get <messageId> --format metadata --json | jq -r '.message.threadId')
  gog gmail thread modify "$THREAD_ID" --add Label_2751606050804256082
```

These ALL fail — do not use:
```
gog gmail label add $ID review-for-delete           # wrong subcommand
gog gmail labels add $ID Label_2751606050804256082   # wrong subcommand
gog gmail labels modify --add review-for-delete $ID  # name rejected, use ID
gog gmail labels modify --add Label_2751606050804256082 $ID  # wrong subcommand
```

### Remove a label

```bash
source ~/.openclaw/.env && \
  gog gmail labels modify -a bikefoolery@gmail.com \
    --remove Label_2751606050804256082 \
    threadId1 threadId2
```

### Confirm a label was applied

```bash
source ~/.openclaw/.env && \
  gog gmail get -a bikefoolery@gmail.com <messageId> | grep label_ids
```

---

## Known Label IDs

| Human Name                  | Label ID                     |
|-----------------------------|------------------------------|
| review-for-delete           | Label_2751606050804256082     |

If a label operation returns `labelId not found` — run `gog gmail labels list`
to find the current ID and update this file and SOUL.md.

---

## exec tool

Used to run bash commands. ALWAYS call it — never describe a command in prose
and stop. If Larry has an exec tool, he uses it immediately.

Correct:
```json
{"command": "source ~/.openclaw/.env && gog auth list"}
```

Never do this:
```
"Here is the command I would run: source ~/.openclaw/.env && gog auth list"
```

---

## write tool

Write or append files.
```json
{"file_path": "/home/thesa/.openclaw/workspace/larry-email-janitor/approved.json", "content": "..."}
{"file_path": "...", "content": "...", "append": true}
```

---

## read tool

```json
{"file_path": "/home/thesa/.openclaw/.env"}
```

---

## Pipeline Scripts

Stage 1 — fetch emails from Gmail:
```bash
bash ~/.openclaw/workspace/larry-email-janitor/scripts/fetch.sh
```
Writes: `pending_review.json`

Stage 3 — apply approved labels:
```bash
bash ~/.openclaw/workspace/larry-email-janitor/scripts/label.sh
```
Reads:  `approved.json`  (Larry MUST write this first)
Writes: `output/logs/results_YYYY-MM-DD.csv`

---

## Workspace File Layout

```
~/.openclaw/workspace/larry-email-janitor/
├── pending_review.json      <- written by fetch.sh, read by Larry
├── approved.json            <- written by Larry, read by label.sh
├── output/
│   └── logs/
│       └── results_YYYY-MM-DD.csv
└── scripts/
    ├── fetch.sh
    └── label.sh
├── metadata/
│   ├── last_processed_date.txt  <- YYYY-MM-DD, updated after each run
│   └── evaluated_emails.log     <- one thread ID per line, never re-processed
├── memory/
│   └── YYYY-MM-DD.md
├── SOUL.md  TOOLS.md  SKILL.md  IDENTITY.md  AGENTS.md  USER.md
└── docs/
```
