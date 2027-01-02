#!/usr/bin/env bash
set -euo pipefail

# A short script to search through all the session files in the .pi/agent/sessions directory
# for messages containing a specific word, and print the filename and a snippet of the message content.
if [[ $# -ne 1 || -z "$1" ]]; then
  printf 'Usage: %s <search term or phrase>\n' "${0##*/}" >&2
  exit 2
fi

term=$1
find "$HOME/.pi/agent/sessions" -name '*.jsonl' -print0 |
  xargs -0 jq -r --arg term "$term" '
    select(.type == "message" and .message.role == "user")
    | (.message.content
       | if type == "string" then .
         else map(select(.type == "text") | .text) | join(" ")
         end) as $text
    | select($text | test($term; "i"))
    | input_filename + "\t" + (($text | gsub("\\s+"; " "))[0:240])
  '
