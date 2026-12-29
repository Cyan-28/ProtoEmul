"""Check every relative Markdown link, and its heading anchor, in the tracked .md files.

Run from anywhere: python tests/check_links.py
"""
import re
import subprocess
import sys
from pathlib import Path
from urllib.parse import unquote

ROOT = Path(__file__).resolve().parents[1]
FENCE = re.compile(r"^ {0,3}(```|~~~).*?(^ {0,3}\1[^\n]*$|\Z)", re.M | re.S)
CODE = re.compile(r"(`+)(?:(?!\n[ \t]*\n).)+?\1", re.S)
# [text](target), ![alt](target), "[name]: target" and HTML href/src
LINK = re.compile(r"\]\(\s*<?([^)\s>]+)>?(?:\s+\"[^\"]*\")?\s*\)"
                  r"|^ {0,3}\[[^\]]+\]:[ \t]*<?([^\s>]+)"
                  r"|\b(?:href|src)=\"([^\"]+)\"", re.M)


def anchors(path):
    """Heading anchors as GitHub builds them, plus explicit HTML ids."""
    text = FENCE.sub("", path.read_text(encoding="utf-8", errors="replace"))
    found = set(re.findall(r"<a\s+(?:id|name)=\"([^\"]+)\"", text))
    seen = {}
    for title in re.findall(r"^ {0,3}#{1,6}[ \t]+(.*?)[ \t#]*$", text, re.M):
        title = re.sub(r"!?\[([^\]]*)\]\([^)]*\)", r"\1", title)
        title = re.sub(r"<[^>`]+>|`", "", title)
        slug = re.sub(r"[^\w\- ]", "", title.strip().lower()).replace(" ", "-")
        count = seen.get(slug, 0)
        seen[slug] = count + 1
        found.add(f"{slug}-{count}" if count else slug)
    return found


def main():
    names = subprocess.check_output(["git", "ls-files", "-z"], cwd=ROOT).decode().split("\0")
    tracked = set(filter(None, names))
    folders = {p.as_posix() for n in tracked for p in Path(n).parents}
    cache, errors, total = {}, [], 0
    for name in sorted(n for n in tracked if n.lower().endswith(".md")):
        text = (ROOT / name).read_text(encoding="utf-8", errors="replace")
        text = CODE.sub("", FENCE.sub("", text))
        for groups in LINK.findall(text):
            link = next(filter(None, groups))
            if re.match(r"[a-zA-Z][\w+.-]*:|//", link):
                continue  # a web or mail address
            total += 1
            path, _, fragment = link.partition("#")
            target = (ROOT / name).parent / unquote(path) if path else ROOT / name
            target = target.resolve()
            try:
                rel = target.relative_to(ROOT).as_posix()
            except ValueError:
                errors.append(f"{name}: {link}: leaves the repository")
                continue
            # Compare with git's list, so that letter case and untracked files count.
            if rel not in tracked and rel not in folders:
                errors.append(f"{name}: {link}: no such tracked file")
            elif fragment and target.suffix.lower() == ".md":
                if target not in cache:
                    cache[target] = anchors(target)
                if unquote(fragment) not in cache[target]:
                    errors.append(f"{name}: {link}: no such heading")
    for error in errors:
        print(error)
    print(f"{total} relative links checked, {len(errors)} broken")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
