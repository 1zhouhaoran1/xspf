"""Run the built MoonBit CLI against independent data and reference tools."""
from __future__ import annotations

import json
from pathlib import Path
import subprocess
import tempfile
from urllib.parse import urljoin
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
BINARY = ROOT / "_build/wasm/debug/build/cmd/main/main.wasm"


def process(*args, cwd=ROOT, data=b"", fail=False):
    result = subprocess.run([str(arg) for arg in args], cwd=cwd, input=data,
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                            timeout=45, check=False)
    if (result.returncode == 0) == fail:
        raise AssertionError((args, result.returncode,
                              result.stderr.decode("utf-8", "replace")[:700],
                              result.stdout.decode("utf-8", "replace")[:350]))
    return result.stdout


def run(*args, **options):
    return process("moonrun", BINARY, "--", *args, **options).decode("utf-8")


if not BINARY.is_file():
    raise SystemExit("Run moon build --target wasm first.")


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
        assert run("copy", original, source, copy, fail=True) == ""
        assert copy.read_bytes() == out and original.read_bytes() == xml.encode()
    original.write_text("<playlist/>", encoding="utf-8")
    assert run("pin", original, source, fail=True) == ""
print("PASS: ElementTree + urljoin preserve every track in four relocation scenarios.")
