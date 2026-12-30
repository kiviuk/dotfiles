# Lynx Search Reference

## Requirements

- `lynx` must be installed and available on `PATH`.
- On macOS, install it with `brew install lynx`.
- The helper scripts use Python 3 standard-library modules only; no pip dependencies or API keys are required.
- The Helium automation profile must exist at `~/.config/helium-automation`.

## Compact search

Use `auto_search.py` for the standard search workflow. DuckDuckGo Lite and Google run through the Helium automation profile on port 9223. The wrapper prints compact result rows:

```bash
python3 {baseDir}/auto_search.py "query" --mode web
python3 {baseDir}/auto_search.py "query" --mode video -n 8
python3 {baseDir}/auto_search.py "query" --mode web --search_engine google --region de -n 6
```

Options:

- `--search_engine duck|google`: search engine; default is `duck`.
- `--region de|int`: search region; `de` is Germany and `int` is international; default is `int`.
- `--mode web|video`: web search or YouTube/video search.
- `-n <num>`: number of results; default is 6.
- `-t <sec>`: fetch timeout; default is 120.
- `--keep-open`: run Helium in a visible desktop window and leave the browser and tab open after the search.

DuckDuckGo Lite uses `kl=de-de` for `de` and `kl=wt-wt` for `int`. Google uses `gl=de&hl=de` for `de` and `gl=us&hl=en` for `int`.

Wait 3 to 5 seconds between search rounds.

The search path uses the Helium automation profile on port 9223. When no browser answers on that port, the helper starts Xvfb and Helium for the call and stops them when the call ends. A browser that is already running is reused and left running. Without `--keep-open`, the search path never uses the visible Helium window. With `--keep-open`, the helper uses your desktop display, leaves the browser running, and keeps the tab open for inspection.

The selected engine and the sites that you follow from its results must be unlocked in the automation profile before use. The required sites are DuckDuckGo Lite, Google, Reddit, X, and YouTube. If a search returns a challenge or block page, the wrapper prints an error and exits with code 1. Stop the search and report the obstacle. Do not retry in a loop.

Result rows that contain a suspended-account marker such as `account suspended` or `user suspended` are ignored on every platform. The filter uses the result text only and does not open the result page.

## Search engines

Use `auto_search.py` for DuckDuckGo Lite or Google searches:

```bash
python3 {baseDir}/auto_search.py "query" --mode web
python3 {baseDir}/auto_search.py "query" --mode web --search_engine google --region de -n 10
python3 {baseDir}/auto_search.py "query" --mode web --search_engine duck --region int -t 120
```

The output includes each result's title, URL, and cleaned snippet.

**Important:** When invoking via the `bash` tool, set `timeout` to 30s. On-demand Helium startup and shutdown need extra time.

## Fetch page content

Use `page_fetch.py` to read a URL in one command:

```bash
# Clean page text
python3 {baseDir}/page_fetch.py "https://example.com/article"

# First 200 lines of a large page
python3 {baseDir}/page_fetch.py "https://example.com/article" -n 200

# Include the link-reference table
python3 {baseDir}/page_fetch.py "https://example.com/article" --links

# Keep raw page boilerplate
python3 {baseDir}/page_fetch.py "https://example.com/article" --raw
```

`page_fetch.py` removes common navigation, headers, footers, forms, scripts, ads, cookie banners, and hidden overlays before passing the content to `lynx`. It also handles UTF-8 output, redirects, and fallback fetching.

### Fetch pages behind a login with Helium

Add `--helium` to load the page in the Helium automation browser and read the rendered HTML. This uses the automation profile's cookies and logins, so it works on sites behind a login. The page is rendered with JavaScript before extraction. Helium fetches keep the raw HTML by default so that content such as comment threads is not lost. Add `--clean` to strip boilerplate from a Helium fetch, but do not use it for comment threads such as Reddit, because it can remove the comments.

Use `--helium` when a plain fetch returns no text, or when the page needs JavaScript. For example, Reddit blocks plain requests. A plain `page_fetch.py` on a Reddit search page prints nothing. Add `--helium` to get the results. Do not fetch a Reddit or x.com page unless the user gave the URL or the URL came from a real search result. If you have a Reddit or x.com URL from the user or from a real search result, call `--helium` directly and skip the plain fetch, because x.com returns no post text without JavaScript and login.

```bash
python3 {baseDir}/page_fetch.py "https://example.com/account" --helium
```

Options:

- `--helium`: fetch through the Helium automation profile on port 9223.
- `--clean`: strip boilerplate from the Helium page. Without it, Helium output keeps raw HTML. Do not use it for comment threads.
- `--links`: include the reference link table.
- `-n <lines>`: limit output to the first N lines.
- `--keep-open`: with `--helium`, run Helium in a visible desktop window and leave the browser and tab open for inspection. The command still prints the extracted text. Use this to solve a challenge or check the page.

Setup:

- On port 9223, `page_fetch.py --helium` starts Xvfb and Helium on the automation profile (`~/.config/helium-automation`) when no browser answers on that port. It stops what it started after the fetch. A browser that is already running is reused and left running. With `--keep-open`, it starts Helium on the desktop display and leaves it running.
- Each fetch opens a new blank tab in Helium, loads the URL, reads `document.documentElement.outerHTML`, and closes that tab. With `--keep-open`, the tab stays open at the loaded page. The tool never navigates your open tabs.
- `--helium` uses only the Python 3 standard library. No pip packages are needed.
- If the Helium endpoint is not found, the command exits with an error. It does not fall back to a normal HTTP fetch or to another browser profile.
- If a page shows an anti-bot challenge, the command exits with an error that names the obstacle. Automatic challenge solving is not available in this workflow. With `--keep-open`, the tab stays open at the challenge page so that you can solve it.

## Deleted Reddit posts

Use the PullPush API to recover deleted or removed Reddit posts and comments:

```
https://api.pullpush.io/reddit/search/submission/?ids=<post_id>
https://api.pullpush.io/reddit/search/comment/?link_id=<post_id>&size=5
```

- PullPush is the community successor. It keeps the Pushshift query style and hosts the old archive.
- API: https://api.pullpush.io/
- Undelete viewer: https://undelete.pullpush.io/

## Invocation rules

- Always invoke the scripts with `python3`; running them through `bash` is incorrect.
- Do not use raw ad-hoc `lynx | head` pipelines. They truncate content unpredictably and often require repeated fetches.
- For direct engine calls, use the complete output by default. Use `-n` only when the page is very large or only an initial section is needed. Router workflows must still return only a compact shortlist.
- When invoking via the `bash` tool, set `timeout` to 30s for search and Helium calls.
- For factual or documentation answers, inspect the relevant fetched pages and report source URLs.
