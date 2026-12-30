---
name: video-search
description: Internal YouTube/video search and metadata workflow routed by search-router.
disable-model-invocation: true
---

# Video Search

1. Get candidate videos through video mode:

   ```bash
   python3 "$HOME/.pi/agent/skills/lynx-search/auto_search.py" "<query>" --mode video -n 8
   ```

   The wrapper adds `site:youtube.com`. Use `--search_engine duck|google` and `--region de|int` when needed. Both engines run through the Helium automation profile on port 9223. Use it for candidate discovery and every multi-round search. Wait 3 to 5 seconds between search rounds. If search returns a challenge or block page, stop and report the obstacle. Do not start with a yt-dlp search.

2. Refine candidate IDs with yt-dlp:

   ```bash
   yt-dlp --skip-download --print "%(id)s | %(title)s | %(channel)s | %(view_count)s views | %(like_count)s likes | %(duration_string)s | %(upload_date)s | %(description).400s" "https://www.youtube.com/watch?v=<id>"
   ```

3. Rank by direct topic match, channel authority, recency, engagement, and chapter or description match. Keep related CDC or SCD topics separate from the requested feature.
4. Optional old names or aliases: add one context-rich query only when a rename is likely. Verify each candidate. Do not treat an alias as a synonym filter.
5. Output a short ranked list with title link, channel, date, duration, views, and one-line reason. Do not paste raw metadata.
