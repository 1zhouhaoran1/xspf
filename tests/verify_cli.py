"""Run the built MoonBit CLI against independent data and reference tools."""

from __future__ import annotations

import argparse
import json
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
options = arguments.parse_args()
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
        or (expected_code != 0 and (result.stdout or not result.stderr.strip()))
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
        '[{"track":1,"track":2}]',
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
    verify_invalid_xml(Path(temp), original, example, source)
print("PASS: XML bases, mirrors, reviewed moves, exclusive output and error reporting verified.")
