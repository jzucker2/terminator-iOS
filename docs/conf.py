"""Sphinx configuration for terminator-iOS's docs site (`make docs`; published to GitHub Pages).

Built like the server's site (https://jzucker2.github.io/terminator/): Markdown pages (MyST)
and the Furo theme, so the two read alike. The pages are the same files GitHub shows, so a link
between them is a plain relative one (`testing.md#a-heading`) and works in both places. A link
to a file outside docs/ is a full GitHub URL, since the site only has the pages.
"""

import re
from pathlib import Path

DOCS = Path(__file__).resolve().parent
ROOT = DOCS.parent

SITE = "https://jzucker2.github.io/terminator-iOS/"
REPO = "https://github.com/jzucker2/terminator-iOS"

# The app's version, from where `make bump` sets it.
_base = (ROOT / "Config" / "Base.xcconfig").read_text()
release = version = re.search(r"^MARKETING_VERSION\s*=\s*(\S+)", _base, re.M).group(1)

project = "terminator-iOS"
copyright = "2026 Jordan Zucker (MIT License)"
html_title = f"terminator-iOS {release}"
html_baseurl = SITE

extensions = ["myst_parser"]
source_suffix = {".md": "markdown"}
# The roadmap's `- [ ]` and `- [x]` items as checkboxes, as GitHub shows them.
myst_enable_extensions = ["tasklist", "html_image"]
# samples/ and design/ are files for the simulator and the icon, not pages.
exclude_patterns = ["_build", ".venv", "samples", "design"]
# GitHub-style anchors for headings, so links like page.md#a-heading work here and on GitHub.
myst_heading_anchors = 4

html_theme = "furo"
html_favicon = "design/app-icon.svg"
html_theme_options = {
    "source_repository": REPO,
    "source_branch": "master",
    "source_directory": "docs/",
}

# `make docs-linkcheck`: the repo's own links may name files not on master yet.
linkcheck_ignore = [
    r"https://github\.com/jzucker2/terminator-iOS(/.*)?",
    r"https://jzucker2\.github\.io/terminator-iOS(/.*)?",
    r"https?://localhost.*",
    r"https?://192\.168\..*",
]
linkcheck_anchors = False
