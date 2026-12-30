#!/usr/bin/env python3
"""Compact web and video search through the Helium automation profile."""
import argparse
import os
import sys

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
if SCRIPT_DIR not in sys.path:
    sys.path.insert(0, SCRIPT_DIR)

from search_lib import REGIONS, SEARCH_ENGINES, compact, search  # noqa: E402


def main():
    parser = argparse.ArgumentParser(
        description=(
            "Compact web and video search. DuckDuckGo Lite and Google run "
            "through the Helium automation profile on port 9223."
        )
    )
    parser.add_argument("query", help="Search query")
    parser.add_argument("--mode", choices=("web", "video"), default="web")
    parser.add_argument(
        "--search_engine",
        "--search-engine",
        dest="search_engine",
        choices=SEARCH_ENGINES,
        default="duck",
        help="Search engine: duck (DuckDuckGo Lite) or google",
    )
    parser.add_argument(
        "--region",
        choices=tuple(REGIONS),
        default="int",
        help="Search region: de (Germany) or int (international)",
    )
    parser.add_argument("-n", "--num", type=int, default=6)
    parser.add_argument(
        "-t", "--timeout", type=int, default=120, help="Fetch timeout in seconds"
    )
    parser.add_argument(
        "--keep-open",
        action="store_true",
        help="Run Helium in a visible window and leave the browser and tab open after the search",
    )
    args = parser.parse_args()

    try:
        rows = search(
            args.query,
            args.mode,
            args.num,
            args.timeout,
            search_engine=args.search_engine,
            region=args.region,
            keep_open=args.keep_open,
        )
    except Exception as exc:
        print(f"Search failed: {compact(str(exc), 240)}", file=sys.stderr)
        sys.exit(1)

    if not rows:
        print("No results found.")
        return

    for index, row in enumerate(rows, start=1):
        title = compact(row.get("title", ""), 140)
        url = compact(row.get("url", ""))
        meta = compact(row.get("meta", ""), 240)
        line = f"{index}. {title} | {url}"
        if meta:
            line += f" | {meta}"
        print(line)


if __name__ == "__main__":
    main()
