///|
fn one_track(fields : String) -> String {
  let xml =
    $|<playlist xmlns="http://xspf.org/ns/0/" version="1">
    $|<trackList><track>\{fields}</track></trackList>
    $|</playlist>
  xml
}

///|
fn rejected(source : String) -> @xspf.XspfError raise {
  try @xspf.inspect_playlist(source, "file:///library/list.xspf") catch {
    e => e
  } noraise {
    _ => fail("expected a rejected playlist")
  }
}

///|
test "report the starting position, track number and candidate of a bad reference" {
  let source =
    #|<playlist xmlns="http://xspf.org/ns/0/" version="1">
    #|<trackList><track/><track><location>ok.ogg</location>
    #|  <location>bad%0G.mp3</location>
    #|</track></trackList></playlist>
  let error = rejected(source)
  assert_true(error is InvalidPlaylist(line=3, column=3, ..))
  assert_true(error.to_string().contains("track 2 location 2"))
  assert_true(error.to_string().contains("hexadecimal"))
}

///|
test "require a file URI or other absolute document URI with a filename" {
  for
    uri in [
      "file:///only/a/dir/", "file:///lists/..", "file:///bad%1.xspf", "file:///a b.xspf",
      "C:\\music\\a.xspf", "C:/music/a.xspf", "https:///bad.xspf", "https://example.org",
      "https://example.org/a#x", "urn:example:doc", "file:///x\n.xspf",
    ] {
    try @xspf.pin(one_track(""), uri) catch {
      InvalidUri(_) => ()
      e => raise e
    } noraise {
      _ => fail("accepted \{uri}")
    }
  }
  let pinned = @xspf.pin(one_track(""), "file:///C:/lists/../a.xspf?rev=2")
  assert_true(pinned.contains("file:///C:/a.xspf?rev=2"))
}

///|
test "playlist creator, album and track number survive relocation" {
  let source =
    #|<playlist version='1' xmlns='http://xspf.org/ns/0/'>
    #|<creator>DJ &amp; friends</creator>
    #|<trackList><track>
    #|  <location>01.ogg</location><creator>乐手</creator>
    #|  <album><![CDATA[🎧 A & B]]></album><trackNum>007</trackNum>
    #|  <duration>9223372036854775807</duration>
    #|  <extension application="urn:sample"><album>Ignore</album><trackNum>-1</trackNum></extension>
    #|</track></trackList></playlist>
  let moved = @xspf.relocate(source, origin, "file:///old/", "file:///new/")
  let p = @xspf.inspect_playlist(moved, "https://mirror.example/list")
  assert_eq(p.creator, Some("DJ & friends"))
  assert_eq(p.tracks[0].creator, Some("乐手"))
  assert_eq(p.tracks[0].album, Some("🎧 A & B"))
  assert_eq(p.tracks[0].track_num, Some(7))
  assert_eq(p.tracks[0].duration_ms, Some(9223372036854775807L))
  assert_eq(p.tracks[0].locations, ["file:///new/lists/01.ogg"])
  assert_true(moved.contains("<album>Ignore</album><trackNum>-1</trackNum>"))
}

///|
test "reject wrong encoding, document types and invalid track metadata" {
  for
    prefix in [
      "<?xml version='1.0' encoding='ISO-8859-1'?>", "<!DOCTYPE playlist>", "<!DOCTYPE playlist [<!ENTITY artist 'A'>]>",
    ] {
    assert_true(rejected(prefix + one_track("")) is InvalidPlaylist(..))
  }
  for
    fields in [
      "<album>A</album><album>B</album>", "<trackNum>2</trackNum><trackNum>3</trackNum>",
      "<trackNum>0</trackNum>", "<trackNum>-1</trackNum>", "<trackNum>2147483648</trackNum>",
      "<trackNum>1_000</trackNum>", "<trackNum>0x01</trackNum>", "<trackNum>1.2</trackNum>",
      "<title><i>track</i></title>", "<identifier>urn:broken:%</identifier>", "<location xml:base='bad%/'>x</location>",
      "<location>C:\\audio\\01.ogg</location>", "<location>https:///song</location>",
      "<location>https://example.org:bad/song</location>",
    ] {
    assert_true(rejected(one_track(fields)) is InvalidPlaylist(..))
  }
}

///|
test "UTF-8 BOM, CRLF, non-BMP text and literal spaces retain stable edit offsets" {
  let xml = "\u{FEFF}<?xml version='1.0' encoding='uTf-8'?>\r\n<!--🎵-->" +
    one_track("<location xml:base='../Live Music/'>01 A%20B.ogg</location>")
  let result = @xspf.absolute(xml, origin)
  let location = "file:///old/Live%20Music/01%20A%20B.ogg"
  assert_eq(
    result,
    @xspf.pin(xml, origin).replace(old="01 A%20B.ogg", new=location),
  )
  assert_eq(@xspf.absolute(result, "file:///backup/x.xspf"), result)
}

///|
test "reject misplaced structural elements, duplicate fields and empty references" {
  for
    fields in [
      "<title>A</title><title>B</title>", "<creator>A</creator><creator>B</creator>",
      "<duration>0</duration><duration>10</duration>", "<track/>", "<trackList/>",
      "<playlist/>", "<location/>", "<identifier>  </identifier>", "<location>audio.flac#one#two</location>",
      "unexpected",
    ] {
    assert_true(rejected(one_track(fields)) is InvalidPlaylist(..))
  }
  for
    extra in [
      "<trackList/>", "<track/>", "<title>A</title><title>B</title>", "<creator>A</creator><creator>B</creator>",
    ] {
    let xml = one_track("").replace(
      old="<trackList>",
      new=extra + "<trackList>",
    )
    assert_true(rejected(xml) is InvalidPlaylist(..))
  }
  let empty = "<playlist version='1' xmlns='http://xspf.org/ns/0/'><trackList/></playlist>"
  assert_eq(@xspf.inspect_playlist(empty, origin).tracks.length(), 0)
  assert_true(
    rejected(empty.replace(old="'1'", new="'0'")) is InvalidPlaylist(..),
  )
  assert_true(
    rejected(empty.replace(old="'1'", new="'2'")) is InvalidPlaylist(..),
  )
}

///|
test "namespace shadowing and nested extension lookalikes do not leak into later tracks" {
  let xml =
    #|<playlist version="1" xmlns="http://xspf.org/ns/0/" xmlns:q="urn:player">
    #|  <title>Collection</title><location>playlist-only.xspf</location>
    #|  <trackList><track>
    #|    <title>First</title><creator>A</creator><location>one.ogg</location>
    #|    <extension application="urn:player" xml:base="bad%/">
    #|      <trackList><track><location>stay</location><duration>x</duration></track></trackList>
    #|    </extension>
    #|    <location xmlns="urn:player">ignore</location>
    #|    <q:location>leave % alone</q:location>
    #|  </track><track><title/><identifier>urn:example:two</identifier></track></trackList>
    #|</playlist>
  let changed = @xspf.relocate(
    xml, origin, "file:///old/lists/", "file:///new/",
  )
  let p = @xspf.inspect_playlist(changed, "file:///other/list.xspf")
  assert_eq(p.title, Some("Collection"))
  assert_eq(p.tracks.length(), 2)
  assert_eq(p.tracks[0].title, Some("First"))
  assert_eq(p.tracks[0].locations, ["file:///new/one.ogg"])
  assert_eq(p.tracks[1].title, Some(""))
  assert_eq(p.tracks[1].identifiers, ["urn:example:two"])
  assert_true(p.tracks[1].locations.is_empty())
  assert_eq(
    changed,
    @xspf.pin(xml, origin).replace(old="one.ogg", new="file:///new/one.ogg"),
  )
}
