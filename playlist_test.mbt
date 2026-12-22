///|
test "namespace prefixes and track-local xml:base" {
  let xml =
    #|<p:playlist xmlns:p="http://xspf.org/ns/0/" xml:base="../music/" version="1">
    #| <p:title>Live &amp; More</p:title><p:trackList>
    #|  <p:track xml:base="disc1/"><p:creator>A</p:creator><p:duration>123</p:duration>
    #|   <p:location>01.ogg</p:location><p:location>https://radio.test/live</p:location>
    #|   <p:extension application="urn:app"><p:location>ignore</p:location></p:extension>
    #|  </p:track><p:track><p:identifier>urn:music:2</p:identifier></p:track>
    #| </p:trackList>
    #|</p:playlist>
  let p = @xspf.inspect_playlist(xml, "file:///a/lists/songs.xspf")
  assert_eq(p.title, Some("Live & More"))
  assert_eq(p.tracks.length(), 2)
  assert_eq(p.tracks[0].locations, [
    "file:///a/music/disc1/01.ogg", "https://radio.test/live",
  ])
  assert_eq(p.tracks[1].identifiers, ["urn:music:2"])
  assert_eq(p.tracks[0].duration_ms, Some(123L))
}

///|
test "reject lookalike markup, incomplete XML and relative document URI" {
  for
    s in [
      "<playlist version=\"1\"><trackList/></playlist>", "<playlist", "<playlist xmlns=\"http://xspf.org/ns/0/\" version=\"1\"/>",
    ] {
    assert_true(
      (Some(@xspf.inspect_playlist(s, "file:///old/list.xspf")) catch {
        _ => None
      })
      is None,
    )
  }
  let empty = "<playlist xmlns=\"http://xspf.org/ns/0/\" version=\"1\"><trackList/></playlist>"
  assert_eq(
    @xspf.inspect_playlist(empty, "https://a.test/list").tracks.length(),
    0,
  )
  assert_true(
    (Some(@xspf.inspect_playlist(empty, "a.xspf")) catch { _ => None }) is None,
  )
}

///|
test "duration accepts decimal milliseconds within the nonnegative Int64 range" {
  let xml =
    #|<playlist xmlns="http://xspf.org/ns/0/" version="0"><trackList>
    #|  <track><duration> 00042 </duration></track>
    #|</trackList></playlist>
  let uri = "file:///music/list.xspf"
  assert_eq(@xspf.inspect_playlist(xml, uri).tracks[0].duration_ms, Some(42L))
  for
    value in [
      "0x10", "0b10", "0o10", "1_000", "-1", "1.5", "9223372036854775808",
    ] {
    let invalid = xml.replace(old="00042", new=value)
    assert_true(
      (Some(@xspf.inspect_playlist(invalid, uri)) catch { _ => None }) is None,
    )
  }
}

///|
test "query, fragment, authority and parent references resolve against the effective XML base" {
  let source =
    #|<playlist version="1" xmlns="http://xspf.org/ns/0/" xml:base="../lists/show.xspf?rev=2">
    #|  <trackList xml:base=""><track xml:base="#part">
    #|    <location>#intro</location>
    #|    <location>?rev=3#intro</location>
    #|    <location>//cdn.example/a/../b.ogg</location>
    #|    <location>../../../audio/track.ogg?q=../a#t/./2</location>
    #|    <identifier xml:base="/catalog/">id/../42</identifier>
    #|    <identifier>urn:example:42</identifier>
    #|  </track></trackList>
    #|</playlist>
  let doc = "https://host.example/store/input/a.xspf"
  let list = @xspf.inspect_playlist(source, doc)
  assert_eq(list.base, "https://host.example/store/lists/show.xspf?rev=2")
  assert_eq(list.tracks[0].locations, [
    list.base + "#intro",
    "https://host.example/store/lists/show.xspf?rev=3#intro",
    "https://cdn.example/b.ogg",
    "https://host.example/audio/track.ogg?q=../a#t/./2",
  ])
  assert_eq(list.tracks[0].identifiers, [
    "https://host.example/catalog/42", "urn:example:42",
  ])
  let pinned = @xspf.pin(source, doc)
  let absolute = @xspf.absolute(source, doc)
  for output in [pinned, absolute] {
    assert_true(@xspf.inspect_playlist(output, "file:///copied.xspf") == list)
  }
}

///|
test "drive roots survive parent traversal and rooted paths in local file references" {
  let input = one_track(
    "<location>../../../live/song.ogg</location>" +
    "<location>/song.ogg</location>" +
    "<location>/D:/music/../../song.flac</location>" +
    "<location>file:///E:/../track.ogg</location>" +
    "<location>file:///unrelated/track.ogg</location>" +
    "<location>//nas/share/song.ogg</location>" +
    "<location>?take=2#solo</location>" +
    "<location xml:base=\"../../../\">../other.ogg</location>",
  )
  let uri = "file:///C:/../lists/set.xspf?take=1"
  let report = @xspf.inspect_playlist(input, uri)
  assert_eq(report.base, "file:///C:/lists/set.xspf?take=1")
  assert_eq(report.tracks[0].locations, [
    "file:///C:/live/song.ogg", "file:///C:/song.ogg", "file:///D:/song.flac", "file:///E:/track.ogg",
    "file:///unrelated/track.ogg", "file://nas/share/song.ogg", "file:///C:/lists/set.xspf?take=2#solo",
    "file:///C:/other.ogg",
  ])
  let pinned = @xspf.pin(input, uri)
  assert_true(
    @xspf.inspect_playlist(pinned, "file:///X:/elsewhere.xspf") == report,
  )
  let absolute = @xspf.absolute(input, uri)
  assert_true(
    @xspf.inspect_playlist(absolute, "file:///X:/elsewhere.xspf") == report,
  )
}

///|
test "a drive-like segment is an ordinary path on web and network hosts" {
  let input = one_track(
    "<location>../../file.ogg</location><location>/other.ogg</location>",
  )
  for base in ["https://example.org", "file://nas"] {
    let tracks = @xspf.inspect_playlist(input, base + "/C:/lists/demo.xspf").tracks
    assert_eq(tracks[0].locations, [base + "/file.ogg", base + "/other.ogg"])
  }
  let single = @xspf.inspect_playlist(input, "file:/d:/lists/demo.xspf")
  assert_eq(single.tracks[0].locations, [
    "file:/d:/file.ogg", "file:/d:/other.ogg",
  ])
}
