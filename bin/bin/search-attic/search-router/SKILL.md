---
name: search-router
description: Route web, docs, news, YouTube/video, and page search requests through DuckDuckGo Lite or Google in the Helium automation profile.
---

# Search Router

Read only one child workflow. Do not load unrelated children.

- Web, docs, news, or facts: `../web-search/SKILL.md`
- YouTube or video search: `../video-search/SKILL.md`
- Fetch or extract one URL: `../page-fetch/SKILL.md`

## Shared rules

- Search and Helium page fetches use the Helium automation profile on port 9223. Use `--search_engine duck|google` and `--region de|int` to select the search engine and region.
- Wait 3 to 5 seconds between search rounds.
- Use `python3`. Set the bash `timeout` to 30s for search and Helium calls. On-demand Helium startup and shutdown need extra time.
- Do not use raw `lynx` pipelines. Use the helper scripts.
- If a search or page returns a challenge or block page, stop and report the obstacle. Do not retry in a loop.
- Return a compact shortlist only. Include title, URL, source, date, and one-line relevance.
- Do not paste raw HTML or long tool output. Cite source URLs.
- Domain searches keep their own router: Gist, PVTG, and Pi sessions are not handled here.
