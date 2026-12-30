#!/usr/bin/env python3
"""Fetch and dump web page content cleanly using lynx."""
import argparse
import os
import sys

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
if SCRIPT_DIR not in sys.path:
    sys.path.insert(0, SCRIPT_DIR)

from fetch_lib import fetch_page_text  # noqa: E402


def main() -> None:
    parser = argparse.ArgumentParser(description="Fetch and dump web page text cleanly via lynx")
    parser.add_argument("url", help="Target URL to fetch")
    parser.add_argument("--raw", action="store_true", help="Do not strip boilerplate navigation/headers/footers")
    parser.add_argument("--clean", action="store_true", help="Strip boilerplate for --helium fetches (Helium keeps raw HTML by default)")
    parser.add_argument("--links", action="store_true", help="Include reference links table at bottom")
    parser.add_argument("-n", "--lines", type=int, default=0, help="Limit output to first N lines")
    parser.add_argument("--helium", action="store_true", help="Fetch through the Helium automation profile on port 9223 (uses your logins and cookies)")
    parser.add_argument(
        "--keep-open",
        action="store_true",
        help="Run Helium in a visible window and leave the browser and tab open after the fetch",
    )
    args = parser.parse_args()

    if args.keep_open and not args.helium:
        parser.error("--keep-open requires --helium")

    backend = "helium" if args.helium else "plain"
    clean = args.clean if args.helium else not args.raw

    try:
        result = fetch_page_text(
            args.url,
            backend=backend,
            clean=clean,
            show_links=args.links,
            max_lines=args.lines,
            keep_open=args.keep_open,
        )
        print(result)
    except Exception as exc:
        if args.helium:
            print(f"Helium fetch failed: {exc}", file=sys.stderr)
            sys.exit(1)
        print(f"Fetch failed: {exc}", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
