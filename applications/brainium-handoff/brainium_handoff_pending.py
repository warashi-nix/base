#!/usr/bin/env python3
"""brainium の :handoff: 付き TODO のうち、本人がまだ取り込んでいないものを列挙する。

task は tasks/events/ のイベントログがあればそこから、無ければ tasks.org から読む。

usage: brainium-handoff-pending CHELLY REPO NAME
"""

import json
import re
import subprocess
import sys
import tarfile
import tempfile
import unicodedata
from pathlib import Path

OPEN = {"TODO", "WIP"}
KEYWORDS = OPEN | {"DONE", "CANCELLED"}
TAG = "handoff"
MAX_BLOB = 4 * 1024 * 1024
EVENTS = "tasks/events"
MAX_ITEMS = 20
MAX_TITLE = 200

HEADING = re.compile(r"^\*+[ \t]+(.*)$")
TAGS = re.compile(r"[ \t]+:([\w@#%:]+):[ \t]*$")
PRIORITY = re.compile(r"^\[#.\][ \t]+")


class Unverifiable(Exception):
    pass


def headings(text):
    for line in text.splitlines():
        match = HEADING.match(line)
        if not match:
            continue
        rest = match[1]
        tags = set()
        tag_match = TAGS.search(rest)
        if tag_match:
            tags = set(tag_match[1].split(":"))
            rest = rest[: tag_match.start()]
        keyword = None
        first, _, after = rest.partition(" ")
        if first in KEYWORDS:
            keyword, rest = first, after
        rest = PRIORITY.sub("", rest.strip())
        yield keyword, " ".join(rest.split()), tags


def requests(text):
    return [title for keyword, title, tags in headings(text) if keyword in OPEN and TAG in tags]


def titles(text):
    return {title for _, title, _ in headings(text)}


def owner_git(repo, *args):
    result = subprocess.run(
        ["git", "-C", repo, *args],
        capture_output=True, encoding="utf-8", errors="replace", check=False,
    )
    if result.returncode != 0:
        raise Unverifiable(f"git {' '.join(args)}: {result.stderr.strip()}")
    return result.stdout


def parse_event(line):
    event = json.loads(line)
    if not (
        isinstance(event, dict)
        and isinstance(event.get("t"), str)
        and isinstance(event.get("k"), str)
        and isinstance(event.get("v", ""), str)
        and all(type(event.get(n, 0)) is int for n in ("w", "c"))
    ):
        raise ValueError("イベントの形が違う")
    return event


def parse_events(text):
    """改行で終わっていない末尾の行は書きかけとみなして読まない。"""
    text = text[: text.rfind("\n") + 1]
    return [parse_event(line) for line in text.splitlines() if line]


def fold(events):
    """キーごとに時計 (w, c) の後のもの、同じなら値の大きいものを採る。tasklog と同じ規則。"""
    latest = {}
    for e in events:
        key = (e["t"], e["k"])
        stamp = (e.get("w", 0), e.get("c", 0), e.get("v", ""))
        if key not in latest or stamp > latest[key]:
            latest[key] = stamp
    tasks = {}
    for (task, key), (_, _, value) in latest.items():
        if value:
            tasks.setdefault(task, {})[key] = value
    return tasks


def read_archive(stream):
    files = {}
    with tarfile.open(fileobj=stream, mode="r|") as archive:
        for member in archive:
            if not member.isfile():
                continue
            if member.size > MAX_BLOB:
                raise Unverifiable(f"専用 clone の {member.name} が大きすぎる ({member.size} bytes)")
            files[member.name] = archive.extractfile(member).read().decode("utf-8", "replace")
    return files


def agent_files(chelly, repo, name, paths):
    """専用 clone の HEAD のファイルを chelly handoff archive の tar で受け取る。

    clone は chelly のコンテナからしか見えず、設定や hook を実行に繋げない読み方も chelly が持つ。
    """
    with tempfile.TemporaryFile() as stderr:
        process = subprocess.Popen(
            [chelly, "handoff", "archive", "--repo", repo, name, *paths],
            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=stderr,
        )
        try:
            files = read_archive(process.stdout)
        except tarfile.TarError:
            # chelly が途中で失敗すると tar が切れる。理由は終了コードと stderr で報せる。
            files = None
        except BaseException:
            process.kill()
            raise
        finally:
            process.stdout.close()
            status = process.wait()
        if status != 0:
            stderr.seek(0)
            lines = stderr.read().decode("utf-8", "replace").strip().splitlines()
            raise Unverifiable(f"chelly handoff archive: {lines[-1] if lines else f'exit {status}'}")
    if files is None:
        raise Unverifiable("chelly handoff archive の出力を tar として読めない")
    return files


def agent_tasks(chelly, repo, name):
    """(イベントを畳んだ task, tasks.org の本文) のどちらかを返す。"""
    files = agent_files(chelly, repo, name, [f"{EVENTS}/", "tasks.org"])
    logs = sorted(
        path for path in files
        if path.startswith(f"{EVENTS}/") and "/" not in path[len(EVENTS) + 1:]
        and path.endswith(".jsonl")
    )
    if logs:
        events = []
        for path in logs:
            events += parse_events(files[path])
        return fold(events), None
    if "tasks.org" not in files:
        raise Unverifiable("専用 clone に tasks/events/ も tasks.org も無い")
    return None, files["tasks.org"]


def owner_events(repo):
    events = []
    for path in sorted((Path(repo) / EVENTS).glob("*.jsonl")):
        events += parse_events(path.read_text(encoding="utf-8", errors="replace"))
    return events


def read_optional(path):
    try:
        return Path(path).read_text(encoding="utf-8", errors="replace")
    except FileNotFoundError:
        return ""


def pending(chelly, repo, name):
    remote = f"remote.handoff-{name}"
    base = owner_git(repo, "config", "--get", f"{remote}.chelly-base").strip()
    try:
        base_tasks = owner_git(repo, "cat-file", "blob", f"{base}:tasks.org")
    except Unverifiable:
        base_tasks = ""
    known = titles(base_tasks)
    for owned in ("tasks.org", "tasks.org_archive"):
        known |= titles(read_optional(Path(repo) / owned))
    owned_events = owner_events(repo)
    known |= {" ".join(e.get("v", "").split()) for e in owned_events if e["k"] == "title"}
    owned_ids = {e["t"] for e in owned_events}

    tasks, org = agent_tasks(chelly, repo, name)
    if tasks is None:
        found = [t for t in requests(org) if t not in known]
    else:
        found = [
            " ".join(fields.get("title", "").split())
            for task, fields in tasks.items()
            if task not in owned_ids
            and fields.get("state") in OPEN
            and fields.get(f"tag:{TAG}")
        ]
    return list(dict.fromkeys(("取り込み前", t) for t in found))


def clean(title):
    title = "".join(c for c in title if unicodedata.category(c)[0] != "C")
    if len(title) > MAX_TITLE:
        title = title[: MAX_TITLE - 1] + "…"
    return title


def main(argv):
    if len(argv) != 4:
        print(__doc__.strip().splitlines()[2], file=sys.stderr)
        return 2
    _, chelly, repo, name = argv
    # launchd と systemd の user service は LANG を渡さないので、locale に依らず UTF-8 で書く。
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    try:
        found = pending(chelly, repo, name)
    except (Unverifiable, OSError, ValueError) as error:
        print(f"{name} の handoff を確かめられない: {clean(str(error))}")
        return 2
    if not found:
        return 0
    print(f"{name} の handoff の依頼が {len(found)} 件ある")
    for state, title in found[:MAX_ITEMS]:
        print(f"- {state}: {clean(title)}")
    if len(found) > MAX_ITEMS:
        print(f"ほか {len(found) - MAX_ITEMS} 件")
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
