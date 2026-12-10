#!/usr/bin/env python3
"""Commit files to a GitHub repository through the REST API.

Used when `git push` to github.com is unreliable (the API host is usually
reachable even when the git endpoint stalls). Creates blobs, a tree on top of
the current branch head, a commit, then force-updates the branch.

Usage:
  python reimpl/tools/gh_push.py --repo OWNER/NAME --token "$TOKEN" \
      --message "ci: ..." --root . \
      .github/workflows/ios.yml reimpl/app/project.yml

  # delete paths (tree entry with null sha)
  python reimpl/tools/gh_push.py ... --delete .github/workflows/probe.yml
"""

from __future__ import annotations

import argparse
import base64
import json
import os
import sys
import time
import urllib.error
import urllib.request

API = "https://api.github.com"


def call(method: str, path: str, token: str, payload=None, allow_404=False):
    data = json.dumps(payload).encode("utf-8") if payload is not None else None
    last = ""
    for attempt in range(4):
        request = urllib.request.Request(API + path, data=data, method=method)
        request.add_header("Authorization", "token " + token)
        request.add_header("Accept", "application/vnd.github+json")
        request.add_header("User-Agent", "ax-build")
        if data is not None:
            request.add_header("Content-Type", "application/json")
        try:
            with urllib.request.urlopen(request, timeout=90) as response:
                body = response.read()
                return json.loads(body) if body else {}
        except urllib.error.HTTPError as exc:
            if exc.code == 404 and allow_404:
                return None
            last = f"HTTP {exc.code}: {exc.read().decode('utf-8', 'replace')}"
            if exc.code >= 500 and attempt < 3:
                time.sleep(2 * (attempt + 1))
                continue
            break
        except (urllib.error.URLError, TimeoutError, ConnectionError) as exc:
            last = str(exc)
            if attempt < 3:
                time.sleep(2 * (attempt + 1))
                continue
            break
    raise SystemExit(f"{method} {path} failed: {last}")


def ensure_branch(repo: str, token: str, branch: str) -> str:
    ref = call("GET", f"/repos/{repo}/git/ref/heads/{branch}", token, allow_404=True)
    if ref:
        return ref["object"]["sha"]
    readme = base64.b64encode(b"# reimplementation\n").decode("ascii")
    call(
        "PUT",
        f"/repos/{repo}/contents/README.md",
        token,
        {"message": "init", "content": readme, "branch": branch},
    )
    ref = call("GET", f"/repos/{repo}/git/ref/heads/{branch}", token)
    return ref["object"]["sha"]


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo", required=True, help="OWNER/NAME")
    parser.add_argument("--token", required=True)
    parser.add_argument("--branch", default="main")
    parser.add_argument("--message", required=True)
    parser.add_argument("--root", default=".")
    parser.add_argument("--delete", nargs="*", default=[])
    parser.add_argument("files", nargs="*")
    args = parser.parse_args()

    if not args.files and not args.delete:
        parser.error("nothing to do")

    head = ensure_branch(args.repo, args.token, args.branch)
    base_tree = call("GET", f"/repos/{args.repo}/git/commits/{head}", args.token)["tree"]["sha"]

    entries = []
    for relative in args.files:
        path = relative.replace("\\", "/")
        while path.startswith("./"):
            path = path[2:]
        path = path.lstrip("/")
        absolute = os.path.join(args.root, path)
        with open(absolute, "rb") as handle:
            content = handle.read()
        blob = call(
            "POST",
            f"/repos/{args.repo}/git/blobs",
            args.token,
            {"content": base64.b64encode(content).decode("ascii"), "encoding": "base64"},
        )
        entries.append({"path": path, "mode": "100644", "type": "blob", "sha": blob["sha"]})
        print(f"blob {path} {len(content)} B")

    for path in args.delete:
        entries.append({"path": path.replace("\\", "/"), "mode": "100644", "type": "blob", "sha": None})
        print(f"delete {path}")

    tree = call(
        "POST",
        f"/repos/{args.repo}/git/trees",
        args.token,
        {"base_tree": base_tree, "tree": entries},
    )
    commit = call(
        "POST",
        f"/repos/{args.repo}/git/commits",
        args.token,
        {"message": args.message, "tree": tree["sha"], "parents": [head]},
    )
    call(
        "PATCH",
        f"/repos/{args.repo}/git/refs/heads/{args.branch}",
        args.token,
        {"sha": commit["sha"], "force": True},
    )
    print(f"commit {commit['sha']}")
    print(f"url https://github.com/{args.repo}/commit/{commit['sha']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
