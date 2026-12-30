#!/usr/bin/env bash
set -euo pipefail

SEARCH_QUERY="soundcore Space 2 Linux microphone HFP PipeWire headset profile"

SCRIPT_FILE="/home/mobe/.pi/agent/skills/websearch/web-search-helium-automation-profile.py"

# use the "normal" website search mode, not the default "lite" mode
python3 "$SCRIPT_FILE" \
    --engine duck \
    --duck-mode go \
    --region int \
    --search "$SEARCH_QUERY" \
    --num 8 \
    --parse-results
