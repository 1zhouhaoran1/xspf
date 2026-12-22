"""Run the built MoonBit CLI against independent data and reference tools."""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path
from urllib.parse import urljoin

ROOT = Path(__file__).resolve().parents[1]
arguments = argparse.ArgumentParser(description=__doc__)
arguments.add_argument(
    "--binary", type=Path, help="test this native executable instead of the Wasm build"
)
arguments.add_argument(
    "--tracks", type=int, default=256, help="size of the generated collection (default 256)"
)
options = arguments.parse_args()
if options.tracks < 1:
    arguments.error("--tracks must be positive")
if options.binary:
    BINARY = options.binary.resolve()
    CLI = [BINARY]
else:
    BINARY = ROOT / "_build/wasm/debug/build/cmd/main/main.wasm"
    CLI = ["moonrun", BINARY, "--"]


def run(*args, expected_code=0, error_contains=None):
    command = [str(arg) for arg in (*CLI, *args)]
    result = subprocess.run(
        command, cwd=ROOT, input=b"", capture_output=True, check=False, timeout=45
    )
    stderr = result.stderr.decode("utf-8", "replace")
    if (
        result.returncode != expected_code
        or (expected_code in (1, 2) and (result.stdout or not result.stderr.strip()))
        or (expected_code == 3 and (not result.stdout or result.stderr))
        or (error_contains and error_contains not in stderr)
    ):
        raise AssertionError(
            (
                command,
                expected_code,
                result.returncode,
                stderr[:700],
                result.stdout.decode("utf-8", "replace")[:350],
            )
        )
    return result.stdout.decode("utf-8")


if not BINARY.is_file():
    raise SystemExit(f"Build the selected CLI first. Missing file {BINARY}")


NS = "{http://xspf.org/ns/0/}"
BASE = "{http://www.w3.org/XML/1998/namespace}base"


def resolved(xml, uri):
    root = ET.fromstring(xml)
    top = root.find(NS + "trackList")
    base = urljoin(urljoin(uri, root.get(BASE, "")), top.get(BASE, ""))
    result = []
    for track in top.findall(NS + "track"):
        location_base = urljoin(base, track.get(BASE, ""))
        result.append(
            [
                urljoin(urljoin(location_base, ref.get(BASE, "")), ref.text.strip())
                for ref in track.findall(NS + "location")
            ]
        )
    return result


def literal_locations(doc):
    tracks = ET.fromstring(doc).find(NS + "trackList").findall(NS + "track")
    return [[item.text.strip() for item in row.findall(NS + "location")] for row in tracks]


def verify_review(folder, original, example):
    """Compare single and overlapping directory pairs, including a destination that is itself a source."""
    source = "file:///music/lists/demo.xspf"
    groups = [
        ("file:///music/", "file:///offline/"),
        ("file:///music/audio/", "file:///music/archive/"),
        ("file:///music/archive/", "file:///new%20drive/"),
    ]
    pairs = [uri for group in groups for uri in group]
    preview = folder / "review 歌单.json"
    output = folder / "relocated.xspf"
    before = resolved(example, source)
    after = [
        ["file:///music/archive/Evening%20Sky.ogg"],
        ["file:///new%20drive/finale.flac", "https://radio.example/finale.flac"],
    ]
    expected = [
        {"track": i + 1, "mirror": 1, "original": row[0], "destination": after[i][0]}
        for i, row in enumerate(before)
    ]
    original.write_bytes(example.encode())
    run("plan", original, source, *pairs, "--output", preview)
    recorded = preview.read_bytes()
    assert json.loads(recorded) == expected
    run("plan", original, source, *pairs, "--output", preview, expected_code=1)
    assert preview.read_bytes() == recorded
    reverse = [uri for group in reversed(groups) for uri in group]
    checked = ["relocate", original, source, *reverse, "--expect-plan", preview]
    run(*checked, "--output", output)
    data = output.read_bytes()
    assert literal_locations(data) == after
    assert resolved(data, "https://elsewhere.example/lists/set.xspf") == after
    assert run("relocate", original, source, *pairs).encode() == data
    assert b"<vlc:id>0</vlc:id>" in data
    run(*checked, "--output", output, expected_code=1)
    assert output.read_bytes() == data
    run(*checked, "--output", original, expected_code=1)
    assert original.read_bytes() == example.encode()
    # Whitespace, key order, a UTF-8 BOM and CRLF do not change a reviewed plan.
    formatted = json.dumps(expected, sort_keys=True, indent=4).replace("\n", "\r\n")
    preview.write_bytes(formatted.encode("utf-8-sig"))
    assert run(*checked).encode() == data
    missing = folder / "must not exist.xspf"
    original.write_bytes(example.replace("finale.flac", "other.ogg").encode())
    run(*checked, "--output", missing, expected_code=1, error_contains="reviewed plan")
    assert not missing.exists()
    original.write_bytes(example.encode())
    for wrong in [
        expected[::-1],
        expected[:1],
        [],
        [dict(expected[0], track=2), expected[1]],
        [dict(expected[0], destination="file:///unreviewed/injected.ogg"), expected[1]],
    ]:
        preview.write_text(json.dumps(wrong), encoding="utf-8")
        run(*checked, "--output", missing, expected_code=1, error_contains="reviewed plan")
        assert not missing.exists()
    for malformed in [
        "{",
        "{}",
        "[{}]",
        json.dumps(expected).replace('"track": 1', '"track": 2, "track": 1'),
        json.dumps([dict(expected[0], extra=True), expected[1]]),
        json.dumps([dict(expected[0], mirror=1.5), expected[1]]),
    ]:
        preview.write_text(malformed, encoding="utf-8")
        run(*checked, "--output", missing, expected_code=1, error_contains="JSON array")
        assert not missing.exists()
    for command in ["inspect", "absolute", "pin"]:
        path = folder / (command + " output")
        run(command, original, source, "--output", path)
        assert path.read_bytes() == run(command, original, source).encode()
        run(command, original, source, "--output", path, expected_code=1)
    for command, args in [
        ("plan", pairs[:-1]),
        ("plan", ["--output", missing]),
        ("plan", [*pairs, "--expect-plan", preview]),
        ("relocate", [*pairs, "--expect-plan"]),
        ("relocate", [*pairs, "--expect-plan", preview, "--expect-plan", preview]),
        ("pin", ["--output", missing, "--output", missing]),
        ("absolute", ["--bad-flag", missing]),
    ]:
        run(command, original, source, *args, expected_code=2)
        assert not missing.exists()


def verify_invalid_xml(folder, original, example, source):
    output = folder / "rejected input.xspf"
    for content, message in [
        (example.replace("UTF-8", "ISO-8859-1").encode(), "UTF-8"),
        (example.replace("<playlist ", "<!DOCTYPE playlist><playlist ").encode(), "document type"),
        (example.replace("finale.flac", "bad%2q.flac").encode(), "track 2 location 1"),
        (example.replace("195000", "-245").encode(), "track 1 duration"),
        (example.replace("195000", "0.2").encode(), "line 9, column 7"),
        (example.encode().replace(b"Sky", b"\xff"), None),
    ]:
        original.write_bytes(content)
        run(
            "absolute",
            original,
            source,
            "--output",
            output,
            expected_code=1,
            error_contains=message,
        )
        assert not output.exists() and original.read_bytes() == content


def verify_audit(folder):
    playlist = ROOT / "examples/audit.xspf"
    source = "file:///music/lists/audit.xspf"
    audio, backup = "file:///music/audio/", "file:///music/backup/"
    before = playlist.read_bytes()
    plain = json.loads(run("audit", playlist, source))
    assert plain["tracks"] == 4 and plain["locations"] == 5
    assert plain["without_locations"] == [{"track": 4, "identifiers": 1}]
    assert plain["duplicates"] == [
        {"track": 3, "first_mirror": 1, "mirror": 2, "location": audio + "intro.ogg"}
    ]
    assert plain["collisions"] == [] and plain["mappings"] == []
    pairs = [audio, backup, "file:///music/unused/", "file:///other/"]
    out = folder / "audit report.json"
    run("audit", playlist, source, *pairs, "--output", out)
    report = json.loads(out.read_bytes())
    assert [rule["matches"] for rule in report["mappings"]] == [3, 0]
    assert report["moved_tracks"] == 2 and report["moved_locations"] == 3
    assert report["collisions"] == [
        {
            "destination": backup + "live.ogg",
            "candidates": [
                {"track": 1, "mirror": 1, "original": backup + "live.ogg"},
                {"track": 2, "mirror": 1, "original": audio + "live.ogg"},
            ],
        }
    ]
    plan = folder / "audit-plan.json"
    run("plan", playlist, source, *pairs, "--output", plan)
    blocked = folder / "collision.xspf"
    reviewed = ["relocate", playlist, source, *pairs, "--expect-plan", plan]
    run(
        *reviewed,
        "--reject-collisions",
        "--output",
        blocked,
        expected_code=1,
        error_contains="collision",
    )
    assert not blocked.exists()
    assert literal_locations(run(*reviewed))[0] == [backup + "live.ogg"]
    run("audit", playlist, source, *pairs, "--reject-collisions", expected_code=2)
    run("audit", playlist, source, *pairs, "--output", out, expected_code=1)
    assert json.loads(out.read_bytes()) == report and playlist.read_bytes() == before


def verify_comparison(folder):
    original = ROOT / "examples/demo.xspf"
    source = "file:///music/lists/demo.xspf"
    destination = "file:///moved/copy.xspf"
    exported = folder / "comparison.xspf"
    report = folder / "changes.json"
    run("absolute", original, source, "--output", exported)
    check = ["verify", original, source, exported, destination]
    positive = json.loads(run(*check))
    assert positive == {
        "matches": True,
        "expected_tracks": 2,
        "actual_tracks": 2,
        "expected_locations": 3,
        "actual_locations": 3,
        "differences": [],
    }
    altered = (
        exported.read_bytes()
        .replace(b"195000", b"195001")
        .replace(b"https://radio.example/", b"https://backup.example/")
        .replace(b"<vlc:id>0", b"<vlc:id>private-payload")
    )
    exported.write_bytes(altered)
    contrast = json.loads(run(*check, expected_code=3))
    assert contrast["matches"] is False
    assert contrast["differences"] == [
        {
            "track": 1,
            "kind": "changed",
            "field": "duration_ms",
            "expected": "195000",
            "actual": "195001",
        },
        {
            "track": 2,
            "index": 2,
            "kind": "changed",
            "field": "location",
            "expected": "https://radio.example/finale.flac",
            "actual": "https://backup.example/finale.flac",
        },
        {"track": 1, "index": 1, "kind": "changed", "field": "extension"},
    ]
    run(*check, "--output", report, expected_code=3)
    assert (
        json.loads(report.read_bytes()) == contrast
        and b"private-payload" not in report.read_bytes()
    )
    run(*check, "--output", report, expected_code=1)
    assert json.loads(report.read_bytes()) == contrast and exported.read_bytes() == altered
    exported.write_bytes(b"<bad/>")
    run(*check, expected_code=1, error_contains="exported playlist")
    run("verify", original, source, exported, expected_code=2)


def verify_relative(folder):
    """Reopen the exported file at its intended location and on a different drive."""
    playlist = folder / "source set.xspf"
    output = folder / "导出 set.xspf"
    source = "file:///old/lists/set.xspf"
    destination = "file:///bundle/lists/set.xspf"
    elsewhere = "file:///D:/copy/lists/set.xspf"
    root = "file:///bundle/"
    pair = ["file:///old/music/", root + "audio/"]
    extension = '<extension application="urn:local"><location>hidden.ogg</location></extension>'
    xml = (
        '<playlist xmlns="http://xspf.org/ns/0/" version="1" xml:base="../">'
        "<image>art/封面.jpg</image><attribution><identifier>id</identifier></attribution>"
        '<trackList xml:base="music/"><track xml:base="disc1/">'
        '<location xml:base="../"><![CDATA[Evening%20Sky.ogg?x=1&b=2#part]]></location>'
        "<location>https://radio.example/backup</location><identifier>../id-1</identifier>"
        f"{extension}</track>\r\n"
        "<track><location>more/<!-- keep -->two.ogg</location>"
        "<location>../music-old/three.ogg</location></track></trackList></playlist>"
    )
    data = xml.encode("utf-8-sig")
    playlist.write_bytes(data)
    plan = folder / "relative-plan.json"
    run("plan", playlist, source, *pair, "--output", plan)
    candidates = resolved(xml, source)
    expected = [[url.replace(*pair) for url in row] for row in candidates]
    command = [
        "relative",
        playlist,
        source,
        destination,
        *pair,
        "--root",
        root,
        "--expect-plan",
        plan,
        "--reject-collisions",
    ]
    run(*command, "--output", output)
    result = output.read_bytes()
    assert resolved(result, destination) == expected
    check = ["verify", playlist, source, output, destination, *pair, "--expect-plan", plan]
    assert json.loads(run(*check))["matches"]
    wrong = json.loads(run("verify", playlist, source, output, elsewhere, *pair, expected_code=3))
    assert [(d["track"], d["index"]) for d in wrong["differences"]] == [(1, 1), (2, 1)]
    assert literal_locations(result) == [
        ["../audio/Evening%20Sky.ogg?x=1&b=2#part", "https://radio.example/backup"],
        ["../audio/more/two.ogg", "file:///old/music-old/three.ogg"],
    ]
    reopened = resolved(result, elsewhere)
    assert reopened == [[url.replace(root, "file:///D:/copy/") for url in row] for row in expected]
    assert json.loads(run("inspect", output, elsewhere))["tracks"][0]["identifiers"] == [
        "file:///old/music/id-1"
    ]
    doc = ET.fromstring(result)
    assert doc.findtext(NS + "image") == "file:///old/art/封面.jpg"
    assert doc.findtext(NS + "attribution/" + NS + "identifier") == "file:///old/id"
    assert result.startswith(b"\xef\xbb\xbf") and b"\r\n" in result
    assert b"xml:base" not in result and b"<!-- keep -->" in result
    assert extension.encode() in result
    assert run("relative", output, destination, destination, "--root", root).encode() == result
    run(*command, "--output", output, expected_code=1)
    assert output.read_bytes() == result and playlist.read_bytes() == data
    failed = folder / "should not exist.xspf"
    plan.write_bytes(b"[]")
    run(*check, "--output", failed, expected_code=1, error_contains="reviewed plan")
    run(*command, "--output", failed, expected_code=1, error_contains="reviewed plan")
    for tail, code in [
        ([], 2),
        ([destination, "--root", "file:///other/"], 1),
        ([destination, "--root", root, "--root", root], 2),
        ([destination, "--expect-plan", plan], 2),
        ([destination, "file:///missing/", root], 1),
        (["file:///directory/"], 1),
    ]:
        run("relative", playlist, source, *tail, "--output", failed, expected_code=code)
    run(
        "relative",
        ROOT / "examples/audit.xspf",
        "file:///music/lists/audit.xspf",
        destination,
        "file:///music/audio/",
        "file:///music/backup/",
        "--reject-collisions",
        "--output",
        failed,
        expected_code=1,
        error_contains="collision",
    )
    assert not failed.exists() and playlist.read_bytes() == data


def verify_collection(folder, count):
    """Resolve a generated collection independently, then compare every candidate in order."""
    playlist = folder / "collection.xspf"
    review = folder / "collection.json"
    result = folder / "moved.xspf"
    uri = "https://music.example/lists/collection.xspf"
    base = "https://music.example/library/"
    rules = {
        base: "file:///archive/",
        base + "disc1/": "file:///concerts/",
        "https://radio.example/": base,
    }
    pairs = [value for pair in rules.items() for value in pair]
    header = (
        '<playlist version="1" xmlns="http://xspf.org/ns/0/" xml:base="../">'
        '<creator>音乐台</creator><trackList xml:base="library/">'
    )
    extension = '<extension application="urn:app"><location>untouched</location></extension>'
    tracks = []
    for i in range(count):
        mirrors = [
            f'<location xml:base="tracks/">song<!--keep-->%20{i}.ogg?x=1&amp;y=2#intro</location>',
            f"<location><![CDATA[https://radio.example/{i}?id=1&quality=2]]></location>",
            f"<location>https://backup.example/unchanged/{i}.ogg</location>",
        ]
        if i % 2:
            mirrors.reverse()
        if i % 5 == 0:
            mirrors.append(mirrors[0])
        if i % 11 == 10:
            mirrors.clear()
        tracks.append(
            f'<track xml:base="disc{i % 4}/">{"".join(mirrors)}'
            f"<identifier>urn:song:{i}</identifier><title>曲目 {i} 🎧</title>"
            f"<duration>{i * 1000}</duration>{extension}</track>"
        )
    xml = "\r\n".join([header, *tracks, "</trackList></playlist>"])
    playlist.write_bytes(xml.encode("utf-8-sig"))
    locations = resolved(xml, uri)
    expected = []
    hits = dict.fromkeys(rules, 0)
    duplicates = []
    for track, mirrors in enumerate(locations, 1):
        first = {}
        for mirror, original in enumerate(mirrors, 1):
            if original in first:
                duplicates.append(
                    {
                        "track": track,
                        "first_mirror": first[original],
                        "mirror": mirror,
                        "location": original,
                    }
                )
            else:
                first[original] = mirror
            prefix = max((k for k in rules if original.startswith(k)), key=len, default=None)
            if prefix:
                hits[prefix] += 1
                destination = rules[prefix] + original[len(prefix) :]
                expected.append(
                    {
                        "track": track,
                        "mirror": mirror,
                        "original": original,
                        "destination": destination,
                    }
                )
                mirrors[mirror - 1] = destination
    report = json.loads(run("audit", playlist, uri, *pairs))
    assert report == {
        "tracks": count,
        "locations": sum(map(len, locations)),
        "tracks_with_mirrors": sum(len(row) > 1 for row in locations),
        "moved_tracks": len({item["track"] for item in expected}),
        "moved_locations": len(expected),
        "without_locations": [
            {"track": i, "identifiers": 1} for i, row in enumerate(locations, 1) if not row
        ],
        "duplicates": duplicates,
        "mappings": [
            {"source": src, "destination": dst, "matches": hits[src]} for src, dst in rules.items()
        ],
        "collisions": [],
    }
    run("plan", playlist, uri, *pairs, "--output", review)
    assert json.loads(review.read_bytes()) == expected
    run(
        "relocate",
        playlist,
        uri,
        *pairs,
        "--expect-plan",
        review,
        "--reject-collisions",
        "--output",
        result,
    )
    data = result.read_bytes()
    assert literal_locations(data) == locations
    assert resolved(data, "file:///elsewhere/copied.xspf") == locations
    assert data.count(extension.encode()) == count
    assert data.count(b"<!--keep-->") == xml.count("<!--keep-->")
    assert data.count(b"\r\n") == xml.count("\r\n")
    assert data.startswith(b"\xef\xbb\xbf")
    assert playlist.read_bytes() == xml.encode("utf-8-sig")
    assert run("absolute", result, "file:///elsewhere/copied.xspf").encode() == data
    portable = folder / "portable.xspf"
    dest = "file:///archive/lists/set.xspf"
    run(
        "relative",
        playlist,
        uri,
        dest,
        *pairs,
        "--expect-plan",
        review,
        "--reject-collisions",
        "--root",
        "file:///archive/",
        "--output",
        portable,
    )
    compact = portable.read_bytes()
    assert resolved(compact, dest) == locations
    assert compact.count(extension.encode()) == count
    assert compact.count(b"<!--keep-->") == xml.count("<!--keep-->")
    assert b"xml:base" not in compact
    verified = json.loads(
        run("verify", playlist, uri, portable, dest, *pairs, "--expect-plan", review)
    )
    assert verified["matches"] and not verified["differences"]
    assert verified["expected_tracks"] == verified["actual_tracks"] == count
    assert (
        verified["expected_locations"] == verified["actual_locations"] == sum(map(len, locations))
    )
    assert resolved(compact, "file:///new/lists/set.xspf") == [
        [url.replace("file:///archive/", "file:///new/") for url in row] for row in locations
    ]
    print(f"PASS: {count} tracks, {sum(map(len, locations))} locations, {len(expected)} moves.")


version = re.search(
    r'^version\s*=\s*"([^"]+)"', (ROOT / "moon.mod").read_text(encoding="utf-8"), re.MULTILINE
)
assert version and run("--version").strip() == f"MoonXSPF {version[1]}"
source = "https://original.example/collection/lists/demo.xspf"
dest = "file:///different/dir/copied.xspf"
example = (ROOT / "examples/demo.xspf").read_text(encoding="utf-8")
with tempfile.TemporaryDirectory(prefix="xspf-") as temp:
    original = Path(temp) / "list.xspf"
    for index, root_base in enumerate(
        ["", "../streams/", "https://cdn.example/set/", "../a&amp;b/"]
    ):
        xml = example.replace("<playlist ", f'<playlist xml:base="{root_base}" ')
        xml = xml.replace("<trackList>", '<trackList xml:base="disc/">')
        xml = xml.replace("<location>finale", '<location xml:base="./set/">finale')
        original.write_bytes(xml.encode())
        expected = resolved(xml, source)
        report = json.loads(run("inspect", original, source))
        assert [t["locations"] for t in report["tracks"]] == expected
        copy = Path(temp) / f"new {index}.xspf"
        run("copy", original, source, copy)
        out = copy.read_bytes()
        assert resolved(out, dest) == expected
        assert b"<vlc:id>0</vlc:id>" in out
        assert run("pin", copy, dest).encode() == out
        materialized = run("absolute", original, source)
        assert resolved(materialized, dest) == expected
        assert literal_locations(materialized) == expected
        cdn = "https://mirror.example/audio%20store/"
        old_dir = expected[0][0].rsplit("/", 1)[0] + "/"
        plan = json.loads(run("plan", original, source, old_dir, cdn))
        new_uri = cdn + expected[0][0][len(old_dir) :]
        assert plan == [
            {"track": 1, "mirror": 1, "original": expected[0][0], "destination": new_uri}
        ]
        moved = run("relocate", original, source, old_dir, cdn)
        assert literal_locations(moved) == [[new_uri], expected[1]]
        assert resolved(moved, dest) == [[new_uri], expected[1]]
        assert "<vlc:id>0</vlc:id>" in moved
        run("relocate", original, source, cdn, old_dir, expected_code=1)
        run("relocate", original, source, old_dir[:-1], cdn, expected_code=1)
        run("copy", original, source, copy, expected_code=1)
        assert copy.read_bytes() == out and original.read_bytes() == xml.encode()
    # Preserve the first mirror while changing the second one.
    original.write_bytes(example.encode())
    move = json.loads(run("plan", original, source, "https://radio.example/", "file:///archive/"))
    assert [(x["track"], x["mirror"]) for x in move] == [(2, 2)]
    final = run("relocate", original, source, "https://radio.example/", "file:///archive/")
    assert resolved(final, dest)[1] == [
        resolved(example, source)[1][0],
        "file:///archive/finale.flac",
    ]
    # Usage errors and rejected input must leave stdout clean for redirection.
    run("inspect", original, expected_code=2)
    run("plan", original, source, "https://radio.example/", "file:///bad%zz/", expected_code=1)
    original.write_text(example.replace("195000", "0x10"), encoding="utf-8")
    run("inspect", original, source, expected_code=1)
    rejected = Path(temp) / "rejected.xspf"
    run("copy", original, source, rejected, expected_code=1)
    assert not rejected.exists()
    original.write_text("<playlist/>", encoding="utf-8")
    run("pin", original, source, expected_code=1)
    verify_review(Path(temp), original, example)
    verify_audit(Path(temp))
    verify_comparison(Path(temp))
    verify_relative(Path(temp))
    verify_invalid_xml(Path(temp), original, example, source)
    verify_collection(Path(temp), options.tracks)
print("PASS: XML bases, mirrors, audits, reviewed moves, portable exports, comparison and errors.")
