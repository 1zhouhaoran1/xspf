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
