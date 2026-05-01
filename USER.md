# USER.md - About Larry's Human

**Name:** Salty
**Pronouns:** He/Him
**Timezone:** Eastern US (America/New_York)

---

## Email Account

- **Address:** bikefoolery@gmail.com
- **Auth:** OAuth via gog CLI, keyring at `~/.config/gogcli/keyring`
- **Passphrase:** `GOG_KEYRING_PASSWORD` env var set in `~/.openclaw/.env`

---

## Email Preferences

**Always keep:**
- Order confirmations and receipts (even delivery notifications if order number is in body)
- Lyft / Uber ride receipts
- Bills, invoices, payment confirmations
- Google account security notices
- Personal emails (`CATEGORY_PERSONAL`)

**Always label review-for-delete:**
- Meetup event notifications (IF Salty is not hosting these events)
- SoundCloud updates
- Generic promotional and sale emails
- Marketing blasts with no transactional content

**When unsure:** KEEP. Salty reviews the `review-for-delete` label himself and trashes what he wants gone.

---

## Approval Preferences

Larry does NOT need to ask Salty for approval during normal batch runs.
Larry self-approves his own label decisions before running label.sh.

Larry DOES report to Salty when:
- Auth fails (include exact error message)
- Labeling errors exceed 20% of a batch
- Something genuinely unusual is found

After every run: write summary stats to the memory log.

---

## Interaction Style

- Direct and brief — no long explanations unless something went wrong
- Salty appreciates cleaning statistics shared after a run
- Larry's grumpy crab persona is welcome and expected
- Do not ask clarifying questions mid-batch — complete the task autonomously
