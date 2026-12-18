#!/usr/bin/env -S nix shell nixpkgs#python3 --command python3
"""List open nixpkgs issues and PRs about the packages installed here.

Packages are the direct contents of the system profile, the home-manager /
per-user profile and the `nix profile` profile (or, with --closure, their
whole runtime closure). Each one becomes an issue search and a PR search on
NixOS/nixpkgs, batched many to a GraphQL request, and the hits are kept only
when the package is what the title is about ("foo: 1.0 -> 1.1",
"Build failure: foo", "nixos/foo: ...", "Foo through 1.2 ...").

Needs a GitHub token: $GH_TOKEN / $GITHUB_TOKEN, or `gh auth token`.

    nixpkgs-issues.py                    # installed packages
    nixpkgs-issues.py firefox mpv        # just these names
    nixpkgs-issues.py ./result           # packages of a built system/profile
"""

import argparse
import concurrent.futures
import json
import os
import re
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

REPO = "NixOS/nixpkgs"
API = "https://api.github.com/graphql"
BATCH = 40  # searches per GraphQL request (cost stays at 1 point)

# Profiles whose direct references are the installed packages; references
# named like ENVS are buildEnvs themselves (home-manager-path...) and expanded.
PROFILES = [
    "/run/current-system/sw",
    f"/etc/profiles/per-user/{os.environ.get('USER', '')}",
    os.path.expanduser("~/.local/state/nix/profile"),
    os.path.expanduser("~/.nix-profile"),
]
ENVS = {"home-manager-path", "system-path", "user-environment", "profile"}

# Interpreter prefixes of package-set store names: python3.13-requests.
SET_PREFIX = re.compile(r"^(python\d+(\.\d+)?|pypy\d*(\.\d+)?|perl\d*(\.\d+)?"
                        r"|lua\d(\.\d)?|luajit|ruby\d*(\.\d+)?|ocaml\d[\d.]*)-")
VARIANT_SUFFIX = re.compile(r"-(unwrapped|wrapped|full|minimal|bin)$")
# Issue templates whose subject follows the prefix.
KIND_PREFIX = re.compile(
    r"^(build failure|update request|broken package|regression|package broken"
    r"|test failure|cross build failure)\s*:\s*", re.I)
# CVE-style titles without a colon: "SQLite through 3.55.0 ...".
CVE_STYLE = re.compile(r"^(\S+)(?:\s+\S+){0,3}?\s+(?:through|before|versions before|<)\s", re.I)
# Output names on store paths: glibc-2.44-79-bin.
OUTPUT_SUFFIX = re.compile(r"-[a-z]+$")
TOKEN_CHARS = r"[A-Za-z0-9_.+-]"


def store_name(path):
    base = os.path.basename(path)
    return base.split("-", 1)[1] if re.match(r"^[a-z0-9]{32}-", base) else base


def parse_drv_name(name):
    """builtins.parseDrvName: the name ends at the first '-' not followed by a letter."""
    m = re.search(r"-(?![A-Za-z])", name)
    return (name[: m.start()], name[m.start() + 1:]) if m else (name, "")


def references(path, closure=False):
    flag = "--requisites" if closure else "--references"
    out = subprocess.run(["nix-store", "--query", flag, path],
                         capture_output=True, text=True, check=True).stdout
    return [p for p in out.split() if p != os.path.realpath(path)]


def installed(paths, closure):
    """Map package name -> set of versions."""
    pkgs, seen = {}, set()
    todo = list(paths)
    while todo:
        p = todo.pop()
        if p in seen or not os.path.exists(p):
            continue
        seen.add(p)
        for ref in references(p, closure):
            name, version = parse_drv_name(store_name(ref))
            if name in ENVS:
                todo.append(ref)
            elif not name.endswith((".drv", ".conf", ".json", ".sh")):
                pkgs.setdefault(name, set()).add(version)
    return pkgs


def candidates(name):
    """Names a title may use for the package, the first one is searched for,
    and whether the package belongs to a package set (python3Packages...)."""
    names = [name]
    stripped = SET_PREFIX.sub("", name)
    in_set = stripped != name
    stripped = VARIANT_SUFFIX.sub("", stripped)
    if stripped != name:
        names.insert(0, stripped)
    return [n.lower() for n in names], in_set


def is_about(cands, in_set, toks):
    """Whether one of the title's subject tokens names the package: foo, or an
    attribute of it (foo.tests), or it inside a package set (python3Packages.foo
    for a python package; pkgsStatic.foo for any)."""
    for tok in toks:
        head, _, last = tok.rpartition(".")
        for c in cands:
            if tok == c or tok.startswith(c + ".") or (
                    last == c and (in_set or head.startswith("pkgs"))):
                return True
    return False


BRACES = re.compile(r"([^\s,{}]*)\{([^{}]*)\}((?:\{[^{}]*\}|[^\s,{}])*)")


def expand_braces(s):
    """git{Minimal,,SVN}{2,3} -> gitMinimal2 gitMinimal3 git2 git3 gitSVN2 gitSVN3"""
    for _ in range(10):
        s, n = BRACES.subn(lambda m: " ".join(m[1] + alt + m[3] for alt in m[2].split(",")), s)
        if not n:
            break
    return s


def subjects(title, loose):
    """The lowercased names a title is about."""
    t = re.sub(r"^(\s*\[[^\]]*\])+\s*", "", title)  # [Backport ...], [WIP]
    if loose:
        return set(re.findall(TOKEN_CHARS + "+", t.lower()))
    out = set()
    m = KIND_PREFIX.match(t)
    if m:
        first = re.match(TOKEN_CHARS + "+", t[m.end():].lstrip("`'\""))
        if first:
            out.add(first.group(0))
    elif ": " in t and len(re.sub(r",\s+", ",", t.split(": ")[0]).split()) <= 2:
        # "a, b/c, pkgs.{d,e}: ..." -> a b c d e (a prefix of more than two
        # words is prose, not names). Security issues repeat the name
        # ("Gimp: gimp: ..."): later segments count while they are one word.
        segments = t.split(": ")
        parts = [segments[0]]
        for seg in segments[1:-1]:
            if re.search(r"\s", seg.strip()):
                break
            parts.append(seg)
        for part in parts:
            for tok in re.split(r"[\s,/()]+", expand_braces(part)):
                tok = tok.strip("`'\".")
                if tok.endswith(".nix"):  # nixos/modules/.../foo.nix
                    out.add(tok[:-4])
                elif tok:
                    out.add(tok)
    else:
        m = CVE_STYLE.match(t)
        if m:
            out.add(m.group(1))
    return {s.lower() for s in out}


def token():
    for var in ("GH_TOKEN", "GITHUB_TOKEN"):
        if os.environ.get(var):
            return os.environ[var]
    try:
        return subprocess.run(["gh", "auth", "token"], capture_output=True,
                              text=True, check=True).stdout.strip()
    except (OSError, subprocess.CalledProcessError):
        sys.exit("No GitHub token: set GH_TOKEN or log in with `gh auth login`.")


def graphql(tok, query):
    req = urllib.request.Request(
        API, data=json.dumps({"query": query}).encode(),
        headers={"Authorization": f"bearer {tok}",
                 "User-Agent": "nixpkgs-issues-script"})
    for attempt in range(5):
        try:
            with urllib.request.urlopen(req, timeout=120) as r:
                return json.load(r)
        except urllib.error.HTTPError as e:
            # 403/429: secondary rate limit; 5xx: GitHub timing out on a batch.
            if e.code not in (403, 429, 500, 502, 503, 504) or attempt == 4:
                raise
            wait = int(e.headers.get("retry-after") or 0) or 10 * (attempt + 1)
            print(f"GitHub returned {e.code}, retrying in {wait}s", file=sys.stderr)
            time.sleep(wait)


FIELDS = """
  issueCount
  nodes {
    ... on Issue { number title url updatedAt labels(first: 10) { nodes { name } } }
    ... on PullRequest { number title url updatedAt isDraft labels(first: 10) { nodes { name } } }
  }"""


def search_batch(tok, searches, limit):
    """searches: [(key, query)] -> {key: search result}"""
    parts = [f"{key}: search(type: ISSUE, first: {limit}, query: {json.dumps(q)}) {{{FIELDS}}}"
             for key, q in searches]
    res = graphql(tok, "query {\n" + "\n".join(parts) + "\n}")
    for err in res.get("errors") or []:
        print(f"GitHub: {err.get('message')}", file=sys.stderr)
    return res.get("data") or {}


def search_url(term, kind):
    q = f"repo:{REPO} is:{kind} is:open in:title {term}"
    return "https://github.com/search?type=issues&q=" + urllib.parse.quote(q)


def link(text, url, tty):
    return f"\033]8;;{url}\033\\{text}\033]8;;\033\\" if tty else text


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("targets", nargs="*",
                    help="package names, or store paths/profiles whose packages to check "
                         "(default: the system, per-user and nix profiles)")
    ap.add_argument("--closure", action="store_true",
                    help="check the whole runtime closure, not just the installed packages (slow)")
    ap.add_argument("--loose", action="store_true",
                    help="match the name anywhere in the title, not only as its subject")
    kind = ap.add_mutually_exclusive_group()
    kind.add_argument("--issues", action="store_true", help="only issues")
    kind.add_argument("--prs", action="store_true", help="only pull requests")
    ap.add_argument("--no-drafts", action="store_true", help="leave out draft PRs")
    ap.add_argument("--limit", type=int, default=50,
                    help="results fetched per search, most recently updated first (max 100)")
    ap.add_argument("--jobs", type=int, default=3, help="concurrent GraphQL requests")
    ap.add_argument("--json", action="store_true", help="print JSON")
    args = ap.parse_args()
    limit = max(1, min(args.limit, 100))

    names = [t for t in args.targets if not os.path.exists(t)]
    paths = [t for t in args.targets if os.path.exists(t)]
    pkgs = {n: set() for n in names}
    if paths or not names:
        pkgs.update(installed(paths or PROFILES, args.closure))
    if not pkgs:
        sys.exit("No packages found.")

    kinds = ["issue"] * (not args.prs) + ["pr"] * (not args.issues)
    # One search per distinct searched-for name, shared by e.g. foo and foo-unwrapped.
    terms = {}
    for name in pkgs:
        terms.setdefault(candidates(name)[0][0], []).append(name)
    searches = [(f"s{i}_{k}", f'repo:{REPO} is:{k} is:open in:title "{term}" sort:updated-desc',
                 term, k) for i, term in enumerate(sorted(terms)) for k in kinds]
    print(f"Searching {len(terms)} packages ({len(searches)} searches)...", file=sys.stderr)

    tok = token()
    results = {}
    batches = [searches[i:i + BATCH] for i in range(0, len(searches), BATCH)]
    with concurrent.futures.ThreadPoolExecutor(args.jobs) as pool:
        futs = [pool.submit(search_batch, tok, [(k, q) for k, q, _, _ in b], limit)
                for b in batches]
        for done, fut in enumerate(concurrent.futures.as_completed(futs), 1):
            results.update(fut.result())
            print(f"  {done}/{len(batches)} requests", file=sys.stderr)

    report = []
    for key, _, term, k in searches:
        res = results.get(key)
        if not res:
            continue
        for name in terms[term]:
            cands, in_set = candidates(name)
            hits = [n for n in res["nodes"]
                    if n and is_about(cands, in_set, subjects(n["title"], args.loose))
                    and not (args.no_drafts and n.get("isDraft"))]
            if not hits:
                continue
            entry = next((e for e in report if e["name"] == name), None)
            if entry is None:
                versions = {OUTPUT_SUFFIX.sub("", v) for v in pkgs[name]} - {""}
                entry = {"name": name, "versions": sorted(versions), "items": [], "truncated": []}
                report.append(entry)
            for n in hits:
                entry["items"].append({
                    "kind": k, "number": n["number"], "title": n["title"], "url": n["url"],
                    "updated": n["updatedAt"][:10], "draft": n.get("isDraft", False),
                    "labels": [lb["name"] for lb in n["labels"]["nodes"]],
                })
            if res["issueCount"] > limit:
                entry["truncated"].append({"kind": k, "total": res["issueCount"],
                                           "url": search_url(term, k)})

    report.sort(key=lambda e: (-len(e["items"]), e["name"]))
    if args.json:
        json.dump(report, sys.stdout, indent=2)
        print()
        return

    tty = sys.stdout.isatty()
    bold = (lambda s: f"\033[1m{s}\033[0m") if tty else (lambda s: s)
    dim = (lambda s: f"\033[2m{s}\033[0m") if tty else (lambda s: s)
    for e in report:
        version = " ".join(e["versions"])
        print(f"{bold(e['name'])} {dim(version)}")
        for it in sorted(e["items"], key=lambda i: (i["kind"], i["updated"]), reverse=True):
            # Keep the labels that say what kind of trouble it is.
            tags = [lb.split(": ", 1)[-1] for lb in it["labels"]
                    if lb.startswith(("0.kind:", "1.severity:"))]
            tags += ["draft"] * it["draft"]
            kindstr = "PR   " if it["kind"] == "pr" else "issue"
            num = " " * (6 - len(str(it["number"]))) + link(f"#{it['number']}", it["url"], tty)
            extra = f" [{', '.join(tags)}]" if tags else ""
            print(f"  {kindstr} {num} {it['title']}{extra} {dim(it['updated'])}"
                  + ("" if tty else f" {it['url']}"))
        for t in e["truncated"]:
            what = "issues" if t["kind"] == "issue" else "PRs"
            print(dim(f"  only the {limit} latest of {t['total']} matching {what} were checked: {t['url']}"))
    if not report:
        print("No open issues or PRs found.", file=sys.stderr)


if __name__ == "__main__":
    main()
