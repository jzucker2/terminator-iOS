#!/usr/bin/env bash
# SessionStart hook for Claude Code (.claude/settings.json): turn on the repo's git hooks
# (.githooks) in this clone, as `make bootstrap` does, so a fresh clone gets them too. They
# refuse commits on master or main and pushes to them, and scan staged changes for secrets.
# GitHub's branch protection on master is the gate that can't be skipped.
git -C "${CLAUDE_PROJECT_DIR:-.}" config core.hooksPath .githooks 2>/dev/null || true
exit 0
