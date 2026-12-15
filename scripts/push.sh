#!/usr/bin/env bash
# Publish this repository. The token is used for the push only and then removed
# from the remote URL, so it never survives in .git/config.
#
#   ./scripts/push.sh https://github.com/<user>/panellingo.git [token]
#   GITHUB_TOKEN=ghp_xxx ./scripts/push.sh git@github.com:<user>/panellingo.git
#
# Without a token it just pushes whatever credentials the machine already has
# (SSH agent, credential helper, or a local path such as a rehearsal bare repo).
set -euo pipefail

remote="${1:-}"
token="${2:-${GITHUB_TOKEN:-${GH_TOKEN:-}}}"
branch="$(git rev-parse --abbrev-ref HEAD)"

if [ -z "$remote" ]; then
  echo "usage: $0 <remote-url> [token]" >&2
  echo "  e.g. $0 https://github.com/you/panellingo.git ghp_xxx" >&2
  exit 2
fi

if [ -n "$(git status --porcelain)" ]; then
  echo "working tree is dirty — commit or stash first" >&2
  git status --short
  exit 1
fi

clean_url="$remote"
if [ -n "$token" ] && [[ "$remote" == https://* ]]; then
  clean_url="${remote#https://}"
  clean_url="${clean_url#*@}"
  authed="https://x-access-token:${token}@${clean_url}"
else
  authed="$remote"
fi

if git remote get-url origin >/dev/null 2>&1; then
  git remote set-url origin "$authed"
else
  git remote add origin "$authed"
fi

echo "pushing ${branch} -> ${clean_url}"
if git push -u origin "$branch"; then
  # keep the token out of .git/config; the branch already tracks origin
  git remote set-url origin "$remote"
  echo "done: $(git rev-list --count "$branch") commits on ${branch}"
else
  git remote set-url origin "$remote"
  echo "push failed — remote URL restored without credentials" >&2
  exit 1
fi
