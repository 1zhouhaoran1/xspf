"""Run the built MoonBit CLI against independent data and reference tools."""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import subprocess
import tempfile
from urllib.parse import urljoin
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
arguments = argparse.ArgumentParser(description=__doc__)
arguments.add_argument("--binary", type=Path, help="test this native executable instead of the Wasm build")
options = arguments.parse_args()
if options.binary:
    BINARY = options.binary.resolve()
    CLI = [BINARY]
else:
    BINARY = ROOT / "_build/wasm/debug/build/cmd/main/main.wasm"
    CLI = ["moonrun", BINARY, "--"]


def run(*args, expected_code=0):
    command = [str(arg) for arg in (*CLI, *args)]
    result = subprocess.run(command, cwd=ROOT, input=b"", capture_output=True, timeout=45)
    if result.returncode != expected_code or (
        expected_code != 0 and (result.stdout or not result.stderr.strip())
    ):
        raise AssertionError((command, expected_code, result.returncode,
                              result.stderr.decode("utf-8", "replace")[:700],
                              result.stdout.decode("utf-8", "replace")[:350]))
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
        result.append([
            urljoin(urljoin(location_base, ref.get(BASE, "")), ref.text.strip())
            for ref in track.findall(NS + "location")
        ])
    return result


source = "https://original.example/collection/lists/demo.xspf"
dest = "file:///different/dir/copied.xspf"
example = (ROOT / "examples/demo.xspf").read_text(encoding="utf-8")
with tempfile.TemporaryDirectory(prefix="xspf-") as temp:
    original = Path(temp) / "list.xspf"
    for index, root_base in enumerate(["", "../streams/", "https://cdn.example/set/", "../a&amp;b/"]):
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
        def literal_locations(doc):
            tracks = ET.fromstring(doc).find(NS+"trackList").findall(NS+"track")
            return [[item.text.strip() for item in row.findall(NS+"location")] for row in tracks]
        assert literal_locations(materialized) == expected
        cdn = "https://mirror.example/audio%20store/"
        old_dir = expected[0][0].rsplit("/",1)[0]+"/"
        plan = json.loads(run("plan", original, source, old_dir, cdn))
        new_uri = cdn + expected[0][0][len(old_dir):]
        assert plan == [dict(track=1,mirror=1,original=expected[0][0],destination=new_uri)]
        moved = run("relocate", original, source, old_dir, cdn)
        assert literal_locations(moved) == [[new_uri],expected[1]]
        assert resolved(moved, dest) == [[new_uri],expected[1]]
        assert "<vlc:id>0</vlc:id>" in moved
        run("relocate", original, source, cdn, old_dir, expected_code=1)
        run("relocate", original, source, old_dir[:-1], cdn, expected_code=1)
        run("copy", original, source, copy, expected_code=1)
        assert copy.read_bytes() == out and original.read_bytes() == xml.encode()
    # Preserve the first mirror while changing the second one.
    original.write_bytes(example.encode())
    move = json.loads(run("plan", original, source, "https://radio.example/", "file:///archive/"))
    assert [(x["track"], x["mirror"]) for x in move] == [(2,2)]
    final = run("relocate", original, source, "https://radio.example/", "file:///archive/")
    assert resolved(final,dest)[1]==[resolved(example,source)[1][0],"file:///archive/finale.flac"]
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
print("PASS: Playlist locations, backup sources, copy safeguards and CLI error reporting verified.")
