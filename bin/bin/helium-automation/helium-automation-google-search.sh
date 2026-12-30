#!/usr/bin/env bash
set -euo pipefail

SEARCH_QUERY="soundcore Space 2 Linux microphone HFP PipeWire headset profile"

SCRIPT_FILE="/home/mobe/.pi/agent/skills/websearch/web-search-helium-automation-profile.py"

python3 "$SCRIPT_FILE" \
    --engine google \
    --region int \
    --search "$SEARCH_QUERY" \
    --num 8 \
    --parse-results
