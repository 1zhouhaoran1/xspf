///|
let mixed =
  #|<?xml version="1.0" encoding="UTF-8"?>
  #|<!-- 🎧 --><p:playlist xmlns:p="http://xspf.org/ns/0/" version="1" xml:base="../">
  #|<p:title>现场</p:title>
  #|<p:trackList xml:base="music/">
  #|  <p:track xml:base="disc1/">
  #|    <p:location xml:base="../"><![CDATA[Evening%20Sky.ogg?x=1&b=2#part]]></p:location>
  #|    <p:location>https://radio.example/backup</p:location>
  #|    <p:identifier>urn:demo:42</p:identifier>
  #|    <p:extension application="urn:app"><p:location>do-not-edit</p:location></p:extension>
  #|  </p:track>
  #|  <p:track><p:location>more/<!-- keep -->two.ogg</p:location><p:location>../music-old/three.ogg</p:location></p:track>
  #|</p:trackList>
  #|</p:playlist>

///|
let origin = "file:///old/lists/set.xspf"

///|
test "pin base, then materialize CDATA and text locations only" {
  let xml = @xspf.absolute(mixed, origin)
  assert_true(
    xml.contains(
      ">file:///old/music/Evening%20Sky.ogg?x=1&amp;b=2#part</p:location>",
    ),
  )
  assert_true(xml.contains("<!-- keep -->"))
  assert_true(xml.contains("<p:location>do-not-edit</p:location>"))
  assert_true(xml.contains("<p:identifier>urn:demo:42</p:identifier>"))
  assert_eq(@xspf.absolute(xml, "https://other.example/new/list.xspf"), xml)
  let read = @xspf.inspect_playlist(xml, "https://other.example/new/list.xspf")
  assert_eq(read.tracks[1].locations, [
    "file:///old/music/more/two.ogg", "file:///old/music-old/three.ogg",
  ])
}

///|
test "preview and rewrite by exact directory boundary with backup URIs" {
  let from = "file:///old/music/"
  let to = "https://cdn.example/a&b/media/"
  let changes = @xspf.plan_moves(mixed, origin, from, to)
  assert_eq(changes.length(), 2)
  assert_eq(changes[0].track, 1)
  assert_eq(changes[1].track, 2)
  assert_eq(changes[1].mirror, 1)
  assert_eq(changes[1].destination, to + "more/two.ogg")
  let moved = @xspf.relocate(mixed, origin, from, to)
  assert_true(moved.contains("https://cdn.example/a&amp;b/media/"))
  let list = @xspf.inspect_playlist(moved, "file:///another/set.xspf")
  assert_eq(list.tracks[0].locations, [
    to + "Evening%20Sky.ogg?x=1&b=2#part",
    "https://radio.example/backup",
  ])
  assert_eq(list.tracks[1].locations, [
    changes[1].destination,
    "file:///old/music-old/three.ogg",
  ])
  assert_eq(list.tracks[0].identifiers, ["urn:demo:42"])
}

///|
test "reject ambiguous mapping and malformed location content" {
  let from = "file:///old/music/"
  for
    target in [
      "../", "file:///new", "file:///a/../x/", "https://example.com/?query", "urn:a/",
      "file:///a b/", "file:///a/#b", from,
    ] {
    assert_true(
      (Some(@xspf.relocate(mixed, origin, from, target)) catch { _ => None })
      is None,
    )
  }
  assert_true(
    @xspf.plan_moves(mixed, origin, "file:///missing/", from).is_empty(),
  )
  assert_true(
    (Some(@xspf.relocate(mixed, origin, "file:///missing/", from)) catch {
      _ => None
    })
    is None,
  )
  let bad = mixed.replace(old="two.ogg", new="<p:title>x</p:title>")
  assert_true((Some(@xspf.absolute(bad, origin)) catch { _ => None }) is None)
}

///|
test "require complete percent escapes in both directory URIs without decoding them" {
  let from = "file:///old/music/"
  let to = "https://cdn.example/100%25/%2f/"
  let moves = @xspf.plan_moves(mixed, origin, from, to)
  assert_eq(moves[1].destination, to + "more/two.ogg")
  for
    invalid in [
      "file:///a%/", "file:///a%2/", "file:///a%zz/", "file:///a%20%2x/",
    ] {
    assert_true(
      (Some(@xspf.plan_moves(mixed, origin, invalid, to)) catch { _ => None })
      is None,
    )
    assert_true(
      (Some(@xspf.relocate(mixed, origin, from, invalid)) catch { _ => None })
      is None,
    )
  }
}

///|
test "only actual media elements change, even with mixed text and comments" {
  let body = "<playlist version='1' xmlns='http://xspf.org/ns/0/'><trackList><track><location>a&amp;b<![CDATA[.flac]]></location></track></trackList></playlist>"
  let out = @xspf.absolute(body, origin)
  assert_eq(
    out,
    @xspf.pin(body, origin).replace(
      old="a&amp;b<![CDATA[.flac]]>",
      new="file:///old/lists/a&amp;b.flac",
    ),
  )
}
