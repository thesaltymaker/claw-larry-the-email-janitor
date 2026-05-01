#!/usr/bin/env bash

set -euo pipefail

WORKSPACE="$HOME/.openclaw/workspace/larry-the-email-janitor"
MAX_AGENT_RETRIES=3

cd "$WORKSPACE"

ROUND=0

while true; do
  ROUND=$((ROUND + 1))
  echo "==> [Round $ROUND] Running fetch..."
  ./scripts/fetch.sh

  # fetch.sh always writes pending_review.json; it writes [] when there's nothing left
  EMAIL_COUNT=$(python3 -c "import json; print(len(json.load(open('pending_review.json'))))")
  if [[ "${EMAIL_COUNT}" == "0" ]]; then
    echo "==> No emails to process. Done after $((ROUND - 1)) round(s)."
    break
  fi

  echo "==> [Round $ROUND] ${EMAIL_COUNT} emails to process. Running agent..."

  ATTEMPT=0
  while true; do
    ATTEMPT=$((ATTEMPT + 1))
    echo "==> [Round $ROUND] Agent attempt ${ATTEMPT}/${MAX_AGENT_RETRIES}..."
    date
    time openclaw agent --agent larry-the-email-janitor --verbose on -m \
      "do not run the fetch script. pending_review.json already exists. disposition the emails in pending_review.json and write the approve.json file. do not remove files when you are done"

    if [[ -s approved.json ]]; then
      echo "==> [Round $ROUND] approved.json written successfully."
      break
    fi

    echo "==> [Round $ROUND] WARNING: approved.json missing or empty after agent run."
    if [[ "${ATTEMPT}" -ge "${MAX_AGENT_RETRIES}" ]]; then
      echo "==> [Round $ROUND] ERROR: agent failed to produce approved.json after ${MAX_AGENT_RETRIES} attempts. Aborting."
      exit 1
    fi
    echo "==> [Round $ROUND] Retrying agent..."
  done

  echo "==> [Round $ROUND] Running label..."
  ./scripts/label.sh

  echo "==> [Round $ROUND] Cleaning up..."
  rm approved.json pending_review.json

  echo "==> [Round $ROUND] Complete. Fetching next batch..."
done
