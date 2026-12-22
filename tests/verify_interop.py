"""Optional local playback-path checks using LibVLC 3 and Xiph's XSPF schemas."""

from __future__ import annotations

import argparse
import shutil
import subprocess
import tempfile
import time
import wave
from pathlib import Path
from urllib.parse import quote, urlsplit
from urllib.request import url2pathname

ROOT = Path(__file__).resolve().parents[1]


def make_sample(path):
    path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(path), "wb") as stream:
        stream.setparams((1, 2, 8000, 0, "NONE", "not compressed"))
        stream.writeframes(b"\0" * 1600)


def read_vlc_paths(vlc, instance, playlist):
    """Preparse the supplied local file without creating a player or playing audio."""
    media = instance.media_new_path(str(playlist))
    try:
        if media.parse_with_options(vlc.MediaParseFlag.local, 5000) != 0:
            raise RuntimeError(f"VLC could not start parsing {playlist}")
        deadline = time.monotonic() + 6
        while not media.get_parsed_status().value and time.monotonic() < deadline:
            time.sleep(0.01)
        if media.get_parsed_status() != vlc.MediaParsedStatus.done:
            raise RuntimeError(f"VLC could not parse {playlist}: {media.get_parsed_status()}")
        items = media.subitems()
        try:
            result = []
            for index in range(items.count()):
                item = items.item_at_index(index)
                try:
                    uri = urlsplit(item.get_mrl())
                    assert uri.scheme == "file" and not uri.netloc, uri
                    result.append(Path(url2pathname(uri.path)))
                finally:
                    item.release()
            return result
        finally:
            items.release()
    finally:
        media.release()


def sample_lists(cli, folder, version):
    original = folder / "lists" / f"set-{version}.xspf"
    original.parent.mkdir(exist_ok=True)
    originals = [folder / "music" / "01 Intro.wav", folder / "live" / "02 终曲.wav"]
    copies = [folder / "new music" / originals[0].name, folder / "new live" / originals[1].name]
    for path in originals + copies:
        make_sample(path)
    tracks = "".join(
        f"<track><location>../{path.parent.name}/{quote(path.name)}</location>"
        f"<title>{path.stem}</title><trackNum>{i}</trackNum><duration>100</duration></track>"
        for i, path in enumerate(originals, 1)
    )
    xml = (
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        f'<playlist xmlns="http://xspf.org/ns/0/" version="{version}">'
        f"<title>Two local samples</title><trackList>{tracks}</trackList></playlist>"
    )
    original.write_bytes(xml.encode())
    mapped = [
        directory.parent.as_uri() + "/"
        for old, new in zip(originals, copies, strict=True)
        for directory in (old, new)
    ]

    def create(command, extension, *args):
        output = folder / f"{command}-{version}.{extension}"
        call = [*cli, command, original, original.as_uri(), *args, "--output", output]
        subprocess.run(call, cwd=ROOT, check=True, timeout=45, stdout=subprocess.PIPE)
        return output

    pinned = create("pin", "xspf")
    absolute = create("absolute", "xspf")
    preview = create("plan", "json", *mapped)
    moved = create("relocate", "xspf", *mapped, "--expect-plan", preview)
    # Export from the already pinned playlist: a leftover root xml:base would
    # still point back to the first location after copying this whole folder.
    bundle = folder / f"旅行 {version}"
    packed = [bundle / "audio" / path.name for path in originals]
    for path in packed:
        make_sample(path)
    bundle_rules = [
        directory.parent.as_uri() + "/"
        for old, new in zip(originals, packed, strict=True)
        for directory in (old, new)
    ]
    reviewed = create("plan", "bundle.json", *bundle_rules)
    relative = bundle / "lists" / f"relative-{version}.xspf"
    relative.parent.mkdir()
    subprocess.run(
        [
            *cli,
            "relative",
            pinned,
            pinned.as_uri(),
            relative.as_uri(),
            *bundle_rules,
            "--expect-plan",
            reviewed,
            "--root",
            bundle.as_uri() + "/",
            "--reject-collisions",
            "--output",
            relative,
        ],
        cwd=ROOT,
        check=True,
        timeout=45,
        stdout=subprocess.PIPE,
    )
    assert b"file:" not in relative.read_bytes()
    copied = folder / f"another folder {version}"
    shutil.copytree(bundle, copied)
    second = copied / relative.relative_to(bundle)
    return [
        (original, originals),
        (pinned, originals),
        (absolute, originals),
        (moved, copies),
        (relative, packed),
        (second, [copied / path.relative_to(bundle) for path in packed]),
    ]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=Path, help="native CLI (default uses the Wasm build)")
    parser.add_argument("--schema-dir", type=Path, help="directory with xspf-[01]_0.7.rng")
    parser.add_argument("--vlc", action="store_true", help="use python-vlc and local LibVLC 3")
    args = parser.parse_args()
    if not args.schema_dir and not args.vlc:
        parser.error("choose --schema-dir, --vlc, or both")
    cli = (
        [args.binary.resolve()]
        if args.binary
        else ["moonrun", ROOT / "_build/wasm/debug/build/cmd/main/main.wasm", "--"]
    )
    if args.schema_dir:
        from lxml import etree

        schemas = {
            version: etree.RelaxNG(file=str(args.schema_dir / f"xspf-{version}_0.7.rng"))
            for version in (0, 1)
        }
        for sample in (ROOT / "examples").glob("*.xspf"):
            schemas[1].assertValid(etree.parse(str(sample)))
    if args.vlc:
        import vlc

        instance = vlc.Instance(
            "--quiet", "--no-audio", "--no-video", "--no-metadata-network-access"
        )
        print("LibVLC", vlc.libvlc_get_version().decode())
    try:
        with tempfile.TemporaryDirectory(prefix="xspf-interop-") as temp:
            for version in (0, 1):
                for path, expected in sample_lists(cli, Path(temp), version):
                    if args.schema_dir:
                        schemas[version].assertValid(etree.parse(str(path)))
                    if args.vlc:
                        actual = read_vlc_paths(vlc, instance, path)
                        assert actual == expected, (path.name, actual, expected)
                    print("PASS", path.relative_to(temp))
    finally:
        if args.vlc:
            instance.release()


if __name__ == "__main__":
    main()
