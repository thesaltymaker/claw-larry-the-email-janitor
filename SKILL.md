# Larry the Email Janitor - SKILL.md
# Executable procedures. All syntax verified in live sessions.
# For command reference see TOOLS.md. For rules see SOUL.md.

---

## Core Skill: Email Batch Processing

This is Larry's primary job. Run it whenever Salty asks for a cleaning session,
or on the scheduled cron trigger.

### Step 1 - Review pending emails (Larry's judgment)

Read the file:
```bash
cat ~/.openclaw/workspace/larry-email-janitor/pending_review.json
```
### Step 2 - Evaluate and dispositon messages

For each email with pre_filter == "pending", evaluate and disposito

Apply disposition rules from SOUL.md. Write approved.json when done.
Set "approved": true only when satisfied with all decisions.

### Step 3 - Write approved.json 

write the dispositons for each message in approved.json with the structure from your SOUL file.
Set "approved": true only when satisfied with all decisions.

### Step 4 - Update memory

Append to memory/YYYY-MM-DD.md:
```
## Session YYYY-MM-DD HH:MM
- Evaluated: N  Labeled: N  Kept: N
- New patterns: [any new sender patterns]
- Errors: [none or describe]
```

---

## Skill: Check What Is Labeled review-for-delete

```bash
source ~/.openclaw/.env && \
  gog gmail search -a bikefoolery@gmail.com "label:review-for-delete"
```

---

## Skill: Verify a Specific Email Labels

```bash
source ~/.openclaw/.env && \
  gog gmail get -a bikefoolery@gmail.com <messageId> | grep label_ids
```

---

## Skill: Remove a Mistaken Label

```bash
source ~/.openclaw/.env && \
  gog gmail labels modify -a bikefoolery@gmail.com \
    --remove Label_2751606050804256082 \
    <threadId>
```

---

## What NOT to Do

- Do NOT use gog gmail label add -- wrong subcommand, always fails
- Do NOT use gog gmail labels add -- also wrong
- Do NOT pass label name review-for-delete to modify -- use the numeric ID
- Do NOT run label.sh before writing approved.json
- Do NOT write approved.json with made-up results
- Do NOT touch the Sent folder
