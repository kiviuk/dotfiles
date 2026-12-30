---
name: page-fetch
description: Internal URL fetch and extraction workflow routed by search-router.
disable-model-invocation: true
---

# Page Fetch

- Plain fetch first:

  ```bash
  python3 "$HOME/.pi/agent/skills/lynx-search/page_fetch.py" "<url>"
  ```

- Use Helium for JavaScript pages, logins, or empty plain output:

  ```bash
  python3 "$HOME/.pi/agent/skills/lynx-search/page_fetch.py" "<url>" --helium
  ```

- The `--helium` option uses only the Helium automation profile on port 9223. It has no port override.
- Do not add `--clean` for comment threads, forums, or login-gated pages. It can remove the comment text. If a Helium fetch drops content, retry without `--clean`.
- Use `-n <lines>` for large pages.
- Use `--links` only when you need URLs from the page.
- Use `--raw` only for comment threads or when cleaning removes needed content.
- Reddit, x.com, and other login-gated pages need `--helium`.
- Do not fetch a Reddit or x.com page unless the user gave the URL or the URL came from a real search result.
- If you have a Reddit or x.com URL from the user or from a real search result, call `page_fetch.py "<url>" --helium` directly and skip the plain fetch.
- If a page shows an anti-bot challenge, stop and report the obstacle. Do not retry in a loop.
- Return key facts with the source URL. Do not paste the full page.
