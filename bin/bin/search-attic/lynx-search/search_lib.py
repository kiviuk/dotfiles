#!/usr/bin/env python3
"""Search library: DuckDuckGo Lite and Google through the Helium automation profile."""
import re
import urllib.parse

import fetch_lib

HELIUM_SEARCH_PORT = 9223
SPACE_RE = re.compile(r"\s+")
BLOCK_TEXT = ("unusual traffic", "not a robot", "enable javascript", "captcha")
SEARCH_ENGINES = ("duck", "google")
REGIONS = {
    "de": {"ddg": "de-de", "google_gl": "de", "google_hl": "de"},
    "int": {"ddg": "wt-wt", "google_gl": "us", "google_hl": "en"},
}
GOOGLE_SEARCH_URL = "https://www.google.com/search"
SUSPENDED_RE = re.compile(
    r"account (?:has been |was |is )?suspended|user suspended|suspended by",
    re.IGNORECASE,
)


def compact(value: str, limit: int = 0) -> str:
    value = SPACE_RE.sub(" ", value or "").strip()
    if limit and len(value) > limit:
        value = value[: limit - 1].rstrip() + "…"
    return value


def norm(value: str) -> str:
    return compact(re.sub(r"[^a-z0-9]+", " ", (value or "").lower()))


def is_suspended_account(row: dict) -> bool:
    text = " ".join(str(row.get(key, "")) for key in ("title", "meta", "snippet"))
    return bool(SUSPENDED_RE.search(text))


def parse_results(dump: str, n: int) -> list[dict]:
    parts = dump.split("\nReferences\n")
    body = parts[0]
    ref_section = parts[1] if len(parts) > 1 else ""

    ref_urls = {}
    for line in ref_section.splitlines():
        match = re.match(r"^\s*(\d+)\.\s+(\S+)", line)
        if match:
            index, link = match.groups()
            if "uddg=" in link:
                parsed = urllib.parse.parse_qs(urllib.parse.urlparse(link).query)
                if "uddg" in parsed:
                    link = parsed["uddg"][0]
            if link.startswith("//"):
                link = "https:" + link
            ref_urls[index] = link

    pattern = re.compile(r"^\s*\d+\.\s+\[(\d+)\]([^\n]+)", re.MULTILINE)
    matches = list(pattern.finditer(body))
    results = []

    for index, match in enumerate(matches):
        ref_index = match.group(1)
        title = match.group(2).strip()
        link = ref_urls.get(ref_index, "")
        start = match.end()
        end = matches[index + 1].start() if index + 1 < len(matches) else len(body)
        raw_snippet = body[start:end].strip()
        cleaned_snippet = " ".join(
            line.strip()
            for line in raw_snippet.splitlines()
            if line.strip()
            and not re.match(r"^[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}(/.*)?$", line.strip())
        )
        result = {
            "title": title,
            "link": link,
            "snippet": cleaned_snippet,
        }
        if is_suspended_account(result):
            continue
        results.append(result)
        if len(results) >= n:
            break

    return results


def _prepare_query(query: str, mode: str) -> str:
    q = query.strip()
    if not q:
        raise ValueError("Search query is empty.")
    if mode == "video" and "site:youtube.com" not in q.lower():
        q = f"site:youtube.com {q}"
    return q


def _region_config(region: str) -> dict:
    config = REGIONS.get(region)
    if config is None:
        raise ValueError(f"Unknown region: {region}")
    return config


def _google_host(host: str) -> bool:
    return host == "google.com" or bool(
        re.match(r"^(?:www\.)?google\.[a-z.]+$", host)
    )


def normalize_result_url(link: str) -> str:
    link = compact(link)
    parsed = urllib.parse.urlparse(link)
    if parsed.path == "/url" and _google_host(parsed.netloc.lower()):
        params = urllib.parse.parse_qs(parsed.query)
        for key in ("q", "url"):
            if params.get(key):
                link = params[key][0]
                break
    return link


def google_results_script(limit: int) -> str:
    return f"""(async () => {{
      for (let i = 0; i < 40; i++) {{
        if (document.querySelectorAll('a h3').length > 0) break;
        await new Promise((resolve) => setTimeout(resolve, 150));
      }}
      const seen = new Set();
      const rows = [];
      for (const h3 of document.querySelectorAll('a h3')) {{
        const anchor = h3.closest('a');
        if (!anchor || !anchor.href || !/^https?:/i.test(anchor.href)) continue;
        if (anchor.closest('[data-text-ad]')) continue;
        const title = (h3.innerText || '').trim();
        if (!title || seen.has(anchor.href)) continue;
        const block = h3.closest('div.MjjYud, div.g, div[data-hveid]') || anchor.parentElement;
        const snippetEl = block
          ? block.querySelector('div.VwiC3b, div[data-sncf], div.IsZvec, div.lEBKkf, span.aCOpRe')
          : null;
        const snippetText = snippetEl ? snippetEl.innerText : (block ? block.innerText : '');
        const snippet = snippetText
          .split(/\\n+/)
          .map((line) => line.trim())
          .filter((line) => line && line !== title)
          .join(' ')
          .trim();
        seen.add(anchor.href);
        rows.push({{ title, url: anchor.href, snippet }});
        if (rows.length >= {max(1, int(limit))}) break;
      }}
      return {{
        pageTitle: document.title,
        pageUrl: location.href,
        htmlStart: document.documentElement.outerHTML.slice(0, 50000),
        bodyText: document.body ? document.body.innerText.slice(0, 20000) : '',
        rows
      }};
    }})()"""


def search_ddg(
    query: str,
    mode: str,
    limit: int,
    timeout: int = 120,
    region: str = "int",
    keep_open: bool = False,
):
    q = _prepare_query(query, mode)
    config = _region_config(region)
    search_url = "https://lite.duckduckgo.com/lite/"
    try:
        raw_html = fetch_lib.submit_form_with_helium(
            search_url,
            "q",
            q,
            clean=False,
            timeout=timeout,
            extra_fields={"kl": config["ddg"]},
            keep_open=keep_open,
        )
    except RuntimeError as exc:
        if "anti-bot challenge" in str(exc).lower():
            raise RuntimeError(
                "DuckDuckGo Lite returned a challenge page. "
                "Complete the challenge in the Helium automation profile on port 9223."
            ) from exc
        raise
    dump = fetch_lib.dump_with_lynx(raw_html, show_links=True)
    low_text = dump[:2000].lower()
    low_html = raw_html[:50000].lower()
    if fetch_lib.find_challenge_marker(raw_html) or any(
        marker in low_text for marker in BLOCK_TEXT
    ) or "sorry/index" in low_html:
        raise RuntimeError(
            "DuckDuckGo Lite returned a challenge or block page. "
            "Complete the challenge in the Helium automation profile on port 9223."
        )
    results = parse_results(dump, limit)
    return [
        {
            "title": compact(result["title"], 140),
            "url": result["link"],
            "meta": compact(result["snippet"], 200),
        }
        for result in results
    ]


def google_rows_from_page(page: dict, limit: int) -> list[dict]:
    if not isinstance(page, dict):
        raise RuntimeError("Google returned no search results page.")
    page_url = str(page.get("pageUrl") or "").lower()
    body_text = str(page.get("bodyText") or "")
    html_start = str(page.get("htmlStart") or "")
    rows = page.get("rows") or []
    has_block_text = any(
        marker in body_text[:3000].lower() for marker in BLOCK_TEXT
    )
    if "sorry/index" in page_url or (
        not rows
        and (
            fetch_lib.find_challenge_marker(html_start)
            or has_block_text
        )
    ):
        raise RuntimeError(
            "Google returned a challenge or block page. "
            "Complete the challenge in the Helium automation profile on port 9223."
        )
    results = []
    seen = set()
    for row in rows:
        if not isinstance(row, dict):
            continue
        title = compact(str(row.get("title") or ""), 140)
        link = normalize_result_url(str(row.get("url") or ""))
        if not title or not link.startswith(("http://", "https://")):
            continue
        if link in seen:
            continue
        candidate = {
            "title": title,
            "link": link,
            "snippet": str(row.get("snippet") or ""),
        }
        if is_suspended_account(candidate):
            continue
        seen.add(link)
        results.append(
            {
                "title": title,
                "url": link,
                "meta": compact(candidate["snippet"], 200),
            }
        )
        if len(results) >= max(1, int(limit)):
            break
    return results


def search_google(
    query: str,
    mode: str,
    limit: int,
    timeout: int = 120,
    region: str = "int",
    keep_open: bool = False,
):
    q = _prepare_query(query, mode)
    config = _region_config(region)
    params = urllib.parse.urlencode(
        {
            "q": q,
            "gl": config["google_gl"],
            "hl": config["google_hl"],
            "num": str(max(1, int(limit))),
        }
    )
    search_url = f"{GOOGLE_SEARCH_URL}?{params}"
    page = fetch_lib.run_script_with_helium(
        search_url,
        google_results_script(limit),
        timeout=timeout,
        keep_open=keep_open,
    )
    return google_rows_from_page(page, limit)


def search(
    query: str,
    mode: str = "web",
    limit: int = 6,
    timeout: int = 120,
    search_engine: str = "duck",
    region: str = "int",
    keep_open: bool = False,
):
    if search_engine == "duck":
        return search_ddg(
            query, mode, limit, timeout, region, keep_open=keep_open
        )
    if search_engine == "google":
        return search_google(
            query, mode, limit, timeout, region, keep_open=keep_open
        )
    raise ValueError(f"Unknown search engine: {search_engine}")
