#!/usr/bin/env python3
"""
GitHub Gist viewer link converter

Uses the GitHub API to look up the real filenames in a gist, so the
original casing is preserved. Markdown files use Docsify-This; source
files use GitHub's native Gist viewer for syntax highlighting and line
numbers. Falls back to URL-based guessing if the API is unavailable.
"""

import json
import re
import sys
import subprocess
import urllib.request
import urllib.error
import urllib.parse

API_TIMEOUT_SECONDS = 5
KNOWN_EXTENSIONS = [
    'md', 'markdown', 'txt', 'py', 'pyw', 'js', 'jsx', 'ts', 'tsx',
    'html', 'css', 'json', 'yaml', 'yml', 'sh', 'bash', 'sql', 'java',
    'c', 'h', 'cc', 'cpp', 'cxx', 'hpp', 'go', 'rs', 'rb', 'php',
    'swift', 'kt', 'kts', 'lua', 'r', 'scala', 'cs', 'xml', 'toml',
]
SOURCE_CODE_EXTENSIONS = set(KNOWN_EXTENSIONS) - {'md', 'markdown'}


def warn(message):
    print(f"Warning: {message}", file=sys.stderr)


def fetch_gist_filenames(gist_id):
    """
    Return the list of filenames in a gist via the GitHub API,
    or None if the lookup fails.
    """
    request = urllib.request.Request(
        f"https://api.github.com/gists/{gist_id}",
        headers={
            "Accept": "application/vnd.github+json",
            "User-Agent": "docsi.py",
        },
    )
    try:
        with urllib.request.urlopen(request, timeout=API_TIMEOUT_SECONDS) as response:
            data = json.load(response)
    except (urllib.error.URLError, OSError, ValueError) as exc:
        warn(f"GitHub API lookup failed ({exc}); guessing filename from URL")
        return None

    filenames = list((data.get("files") or {}).keys())
    return filenames or None


def slugify_filename(name):
    """
    Mirror the gist anchor slug for a filename:
    'Sussman-object-oriented.md' -> 'sussman-object-oriented-md'
    """
    return re.sub(r'[^a-z0-9]', '-', name.lower())


def guess_filename_from_slug(slug):
    """
    Best-effort guess of a filename from a lowercased slug.
    Only used when the API lookup is unavailable.
    """
    if '-' in slug:
        parts = slug.rsplit('-', 1)
        if parts[1].lower() in KNOWN_EXTENSIONS:
            return '.'.join(parts)
    return slug


def fetch_gist_content(username, gist_id, filename):
    """Fetch one public Gist file to inspect fixed image dimensions."""
    encoded_filename = urllib.parse.quote(filename, safe="")
    url = f"https://gist.githubusercontent.com/{username}/{gist_id}/raw/{encoded_filename}"
    request = urllib.request.Request(url, headers={"User-Agent": "docsi.py"})
    try:
        with urllib.request.urlopen(request, timeout=API_TIMEOUT_SECONDS) as response:
            return response.read().decode("utf-8", "replace")
    except (urllib.error.URLError, OSError) as exc:
        warn(f"could not inspect Gist file dimensions ({exc}); using default content width")
        return None


def html_attribute(tag, name):
    """Return a quoted or unquoted HTML attribute value, if present."""
    match = re.search(
        rf"\b{name}\s*=\s*(?:\"([^\"]*)\"|'([^']*)'|([^\s>]+))",
        tag,
        re.IGNORECASE,
    )
    if not match:
        return None
    return next(value for value in match.groups() if value is not None)


def pixel_dimension(value):
    """Parse a pixel or unitless image dimension; ignore percentages."""
    if value is None:
        return None
    match = re.fullmatch(r"\s*(\d+(?:\.\d+)?)\s*(?:px)?\s*", value, re.IGNORECASE)
    return int(float(match.group(1)) + 0.999999) if match else None


def markdown_content_width(markdown):
    """Keep the Markdown column at least as wide as fixed-width HTML images."""
    content_width = 1650
    for tag in re.findall(r"<img\b[^>]*>", markdown, re.IGNORECASE):
        width = pixel_dimension(html_attribute(tag, "width"))
        height = pixel_dimension(html_attribute(tag, "height"))
        style = html_attribute(tag, "style") or ""
        if width is None:
            style_width = re.search(
                r"(?:^|;)\s*width\s*:\s*(\d+(?:\.\d+)?)\s*(?:px)?\s*(?:;|$)",
                style,
                re.IGNORECASE,
            )
            width = pixel_dimension(style_width.group(1)) if style_width else None
        if width is not None:
            content_width = max(content_width, width)
        elif height is not None:
            warn("image has a fixed height but no fixed width; inspect its preview for stretching")
    return content_width


def choose_filename(fragment, filenames):
    """
    Pick the filename for the docsify homepage.

    fragment:  the URL fragment without '#', e.g. 'file-sussman-object-oriented-md'
    filenames: real filenames from the API, or None if the lookup failed
    """
    slug = fragment[len('file-'):].lower() if fragment and fragment.startswith('file-') else None

    if filenames:
        if slug:
            for name in filenames:
                if slugify_filename(name) == slug:
                    return name
            warn(f"no gist file matches '{fragment}'; guessing filename from URL")
        elif len(filenames) == 1:
            return filenames[0]
        elif 'README.md' in filenames:
            return 'README.md'
        else:
            return filenames[0]

    if slug:
        filename = guess_filename_from_slug(slug)
    else:
        return "README.md"

    if '.' not in filename:
        filename += '.md'
    return filename


def convert_gist_to_viewer(gist_url):
    """
    Return a Docsify-This URL for Markdown or a native Gist URL for source files.

    Docsify-This parses source files as Markdown, which can collapse their
    line breaks. GitHub's Gist page provides syntax highlighting and line numbers.
    """
    # Clean up the URL
    gist_url = gist_url.replace('\\#', '#')

    # Extract username and gist ID
    match = re.match(r'https://gist\.github\.com/([^/]+)/([a-f0-9]+)', gist_url)
    if not match:
        return None

    username, gist_id = match.groups()
    fragment = gist_url.split('#', 1)[1] if '#' in gist_url else None

    filenames = fetch_gist_filenames(gist_id)
    filename = choose_filename(fragment, filenames)

    extension = filename.rsplit('.', 1)[-1].lower() if '.' in filename else ''
    if extension in SOURCE_CODE_EXTENSIONS:
        return f"https://gist.github.com/{username}/{gist_id}#file-{slugify_filename(filename)}"

    # Apply the approved Docsify-This look to Markdown Gists. Derive a safe
    # content width from fixed-size images rather than squeezing them.
    markdown = fetch_gist_content(username, gist_id, filename)
    content_width = markdown_content_width(markdown) if markdown is not None else 1650
    raw_gist_url = f"https://gist.githubusercontent.com/{username}/{gist_id}/raw"
    return (
        f"https://docsify-this.net/?basePath={raw_gist_url}&homepage={filename}"
        f"&dark-mode=on&hide-credits=true&core-theme-styles=true"
        f"&theme-color=DF6464&theme-color-dark-mode=DF6464"
        f"&link-color=DF6464&link-color-dark-mode=DF6464"
        f"&link-color-hover=F08080&link-color-hover-dark-mode=F08080"
        f"&max-width={content_width}px&font-family=ui-monospace,monospace"
        f"&font-size=16px&line-height=1.75&header-weight=700"
        f"&sidebar=true#/"
    )


def copy_to_clipboard(text):
    """Copy text to macOS clipboard using pbcopy"""
    try:
        subprocess.run(
            ["pbcopy"],
            input=text,
            text=True,
            check=True
        )
    except Exception:
        pass  # fail silently if pbcopy is unavailable


def main():
    if len(sys.argv) != 2:
        print("Usage: ./docsi.py <gist-url>")
        print("\nExamples:")
        print("  ./docsi.py 'https://gist.github.com/<user>/<gist-id>'")
        print("  ./docsi.py 'https://gist.github.com/<user>/<gist-id>#file-<filename>-md'")
        print("  ./docsi.py https://gist.github.com/kiviuk/d28351e6ec0afb41011382dbdc539681")
        print("\nThe #file-... fragment is optional; filenames are looked up via the GitHub API.")
        print("\nOutput: ")
        print("  - Prints a viewer URL: Docsify-This for Markdown, GitHub Gist for source files.")
        print("  - and copies the URL to clipboard (macOS pbcopy).")
        sys.exit(1)

    gist_url = sys.argv[1]
    viewer_url = convert_gist_to_viewer(gist_url)

    if viewer_url:
        print(viewer_url)
        copy_to_clipboard(viewer_url)
    else:
        print("Error: Invalid Gist URL")
        sys.exit(1)


if __name__ == "__main__":
    main()
