---
name: web-search
description: Internal web search workflow routed by search-router.
disable-model-invocation: true
---

# Web Search

1. Run the compact search wrapper:

   ```bash
   python3 "$HOME/.pi/agent/skills/lynx-search/auto_search.py" "<query>" --mode web -n 6
   ```

   Use `--search_engine duck|google` and `--region de|int` when the request needs a specific engine or region. Both engines run through the Helium automation profile on port 9223.

2. Start with 1 to 2 focused queries. Use `site:`, exact quotes, and date terms only when needed. If results are weak, refine the query and retry, two rounds at most. Wait 3 to 5 seconds between rounds.
3. If a search returns a challenge or block page, stop and report the obstacle. Do not retry in a loop.
4. Fetch top sources only when facts need verification. Use `../page-fetch/SKILL.md`.
5. Output a short ranked list: title, URL, source, date, and one-line relevance. Do not dump raw results.
