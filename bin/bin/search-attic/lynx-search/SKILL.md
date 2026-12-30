---
name: lynx-search
description: Internal DuckDuckGo Lite and Google search and Helium fetch engine used by search-router. Do not auto-invoke.
disable-model-invocation: true
compatibility: Requires Python 3, lynx, Xvfb, and Helium on PATH; no API keys or third-party Python packages are required. The helper starts Xvfb and Helium on the automation profile on port 9223 when no browser answers on that port.
---

# Lynx Search Engine

Internal helper for `search-router` children. Use `python3`, not `bash`.

## Compact search

```bash
python3 {baseDir}/auto_search.py "<query>" --mode web
python3 {baseDir}/auto_search.py "<query>" --mode video
python3 {baseDir}/auto_search.py "<query>" --mode web --search_engine google --region de -n 4
python3 {baseDir}/auto_search.py "<query>" --mode web --keep-open
```

The default search engine is `duck` (DuckDuckGo Lite). Use `--search_engine google` for Google. The default region is `int` (international). Use `--region de` for Germany. DuckDuckGo Lite uses `kl=de-de` for Germany and `kl=wt-wt` for international. Google uses `gl=de&hl=de` for Germany and `gl=us&hl=en` for international.

Both engines run through the Helium automation profile on port 9223. The automation profile uses `~/.config/helium-automation`. When no browser answers on port 9223, the helper starts Xvfb and Helium for the call and stops them when the call ends. A browser that is already running is reused and left running. Without `--keep-open`, the search path never uses the visible Helium window. With `--keep-open`, the helper uses your desktop display, leaves the browser running, and keeps the tab open for inspection.

Wait 3 to 5 seconds between search rounds. If a search returns a challenge or block page, stop and report the obstacle. The challenge must be solved in the automation profile. Do not retry in a loop.

## Page fetch

```bash
python3 {baseDir}/page_fetch.py "<url>"
python3 {baseDir}/page_fetch.py "<url>" --helium
python3 {baseDir}/page_fetch.py "<url>" --helium --keep-open
```

Use `--helium` for JavaScript pages, logins, x.com, Reddit, or empty plain output. Use `--helium` for Reddit or x.com URLs that come from the user or from a real search result. Add `--clean` only when you need to reduce Helium output. Do not use `--clean` for comment threads, because it can remove the comments. The Helium backend uses only the automation profile on port 9223. There is no port override. Add `--keep-open` with `--helium` to run Helium in a visible desktop window. The browser and the tab stay open after the command, so you can inspect a challenge or login page. Without `--keep-open`, the tab closes after extraction.

## Rules

- Set bash `timeout` to 30s for search and Helium calls. On-demand Helium startup and shutdown need extra time.
- Do not use raw `lynx` pipelines.
- Report source URLs for fetched content.
- If a page shows an anti-bot challenge, stop and report the obstacle. Automatic challenge solving is not available in this workflow.

Read [the web-search reference](references/web-search.md) for flags, setup, and edge cases.
