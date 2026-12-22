///|
test "move a self-contained subtree twice, retaining external and backup locations" {
  let from = "file:///old/music/"
  let to = "file:///bundle/audio/"
  let dest = "file:///bundle/lists/set.xspf"
  let preview = @xspf.plan_moves(mixed, origin, from, to)
  let portable = @xspf.relative(
    mixed,
    origin,
    dest,
    root="file:///bundle/",
    mappings=[(from, to)],
    expected=preview,
    reject_collisions=true,
  )
  assert_false(portable.contains("xml:base"))
  assert_false(portable.contains("file:///bundle/"))
  assert_true(portable.contains("../audio/Evening%20Sky.ogg?x=1&amp;b=2#part"))
  assert_true(portable.contains("../audio/more/two.ogg<!-- keep -->"))
  assert_true(portable.contains("file:///old/music-old/three.ogg"))
  assert_true(portable.contains("<p:location>do-not-edit</p:location>"))
  let second = @xspf.inspect_playlist(
    portable, "file:///D:/trip/lists/set.xspf",
  )
  assert_eq(second.tracks[0].locations, [
    "file:///D:/trip/audio/Evening%20Sky.ogg?x=1&b=2#part", "https://radio.example/backup",
  ])
  assert_eq(second.tracks[1].locations, [
    "file:///D:/trip/audio/more/two.ogg", "file:///old/music-old/three.ogg",
  ])
  assert_eq(second.tracks[0].identifiers, ["urn:demo:42"])
  assert_eq(
    @xspf.relative(portable, dest, dest, root="file:///bundle/"),
    portable,
  )
}

///|
test "relative output preserves identifiers, attributions, cover art and opaque elements" {
  let xml =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<playlist xmlns="http://xspf.org/ns/0/" xml:base = '../' version="1">
    #|  <location>catalog/main.xspf</location>
    #|  <identifier>catalog/id</identifier>
    #|  <info>about</info><image>cover.png</image>
    #|  <license>terms</license>
    #|  <attribution xml:base="prior/">
    #|    <location>old.xspf</location><identifier>old-id</identifier>
    #|  </attribution>
    #|  <link rel="urn:site">docs/a?x=1&amp;y=2</link>
    #|  <extension application="urn:app"><image>do-not-edit</image></extension>
    #|  <trackList xml:base='music/'><track xml:base="disc/">
    #|    <location xml:base="../">one.ogg</location>
    #|    <identifier xml:base="../ids/">a<!--ID-->1</identifier>
    #|    <identifier>urn:entry:2</identifier>
    #|    <info><![CDATA[readme]]><?note ok?></info><image>art.png</image>
    #|    <link rel="urn:meta">meta</link><meta rel="urn:artist">樂團</meta>
    #|    <extension application="urn:player" xml:base="ignore%z"><location>../not-a-track</location></extension>
    #|  </track></trackList>
    #|</playlist>
  let dest = "file:///old/index.xspf"
  let output = @xspf.relative(xml, origin, dest)
  for
    expected in [
      "<location>file:///old/catalog/main.xspf</location>", "<identifier>file:///old/catalog/id</identifier>",
      "<info>file:///old/about</info>", "<image>file:///old/cover.png</image>", "<license>file:///old/terms</license>",
      "<location>file:///old/prior/old.xspf</location>", "<identifier>file:///old/prior/old-id</identifier>",
      "file:///old/docs/a?x=1&amp;y=2", "<extension application=\"urn:app\"><image>do-not-edit</image></extension>",
      "<location>music/one.ogg</location>", "file:///old/music/ids/a1<!--ID-->",
      "<identifier>urn:entry:2</identifier>", "<info>file:///old/music/disc/readme<?note ok?></info>",
      "<image>file:///old/music/disc/art.png</image>", ">file:///old/music/disc/meta</link><meta rel=\"urn:artist\">樂團</meta>",
      "xml:base=\"ignore%z\"><location>../not-a-track</location></extension>",
    ] {
    assert_true(output.contains(expected), msg=expected)
  }
  let reopened = @xspf.inspect_playlist(output, "file:///new/index.xspf")
  assert_eq(reopened.tracks[0].locations, ["file:///new/music/one.ogg"])
  assert_eq(reopened.tracks[0].identifiers, [
    "file:///old/music/ids/a1", "urn:entry:2",
  ])
  assert_eq(@xspf.relative(output, dest, dest), output)
}

///|
fn check_written(target : String, dest : String, text : String) -> Unit raise {
  let input = one_track("<location>" + target + "</location>")
  let out = @xspf.relative(input, origin, dest)
  assert_true(out.contains("<location>" + text + "</location>"), msg=out)
  assert_eq(@xspf.relative(out, dest, dest), out)
}

///|
test "file and directory names, literal colons, empty suffixes and escaped octets" {
  let dest = "file:///lists/set.xspf?revision=2"
  for
    item in [
      ("file:///lists/set.xspf", "set.xspf"),
      ("file:///lists/set.xspf?revision=2#t=2", "set.xspf?revision=2#t=2"),
      ("file:///lists/a:one.ogg", "./a:one.ogg"),
      ("file:///lists/urn:example/a", "./urn:example/a"),
      ("file:///lists/one%2ftwo%23.ogg?#", "one%2ftwo%23.ogg?#"),
      ("file:///lists/%E5%A4%9C.ogg?x=a/b#t=20", "%E5%A4%9C.ogg?x=a/b#t=20"),
      ("file:///lists/", "./"),
      ("file:///lists", "../lists"),
      ("file:///", "../"),
      ("file:/lists/音乐.ogg", "音乐.ogg"),
      ("file:///lists/a//b", "file:///lists/a//b"),
      ("file:///lists/%2e%2E/song", "file:///lists/%2e%2E/song"),
      ("urn:example:media:42", "urn:example:media:42"),
    ] {
    check_written(item.0, dest, item.1)
  }
}

///|
test "never traverse a drive, UNC share or authority to produce relative paths" {
  let drive = "file:///D:/sets/today.xspf"
  check_written("file:/D:/audio/a", drive, "../audio/a")
  for
    item in [
      "file:///E:/other/b", "file:///d:/audio/a", "file:///audio/a", "file://nas/D:/a",
    ] {
    check_written(item, drive, item)
  }
  let share = "file://NAS/share/lists/one.xspf"
  check_written("file://nas/share/tracks/a", share, "../tracks/a")
  for
    item in [
      "file://other/share/tracks/a", "file://nas/share2/tracks/a", "file:///share/tracks/a",
    ] {
    check_written(item, share, item)
  }
  let web = "https://EXAMPLE.org:8443/lists/one.xspf"
  check_written("HTTPS://example.org:8443/audio/f.ogg", web, "../audio/f.ogg")
  for
    item in [
      "http://example.org:8443/live", "https://example.org/live", "https://example.org:443/live",
      "https://user@example.org:8443/live", "https://other.example.org:8443/live",
    ] {
    check_written(item, web, item)
  }
}

///|
test "a relative root is a URI directory and must include the destination document" {
  let xml = one_track(
    "<location>file:///album/audio/a.ogg</location>" +
    "<location>file:///album-2/b.ogg</location>" +
    "<location>file:///album%2Fa/c.ogg</location>",
  )
  let dest = "file:///album/lists/index.xspf"
  let output = @xspf.relative(xml, origin, dest, root="FILE:/album/")
  assert_true(output.contains(">../audio/a.ogg<"))
  assert_true(output.contains(">file:///album-2/b.ogg<"))
  assert_true(output.contains(">file:///album%2Fa/c.ogg<"))
  for
    boundary in [
      "file:///other/", "file:///album", "file:///album/../", "file:///album/?key=1",
    ] {
    try @xspf.relative(xml, origin, dest, root=boundary) catch {
      InvalidMapping(_) => ()
      e => raise e
    } noraise {
      _ => fail("accepted invalid relative root \{boundary}")
    }
  }
  try @xspf.relative(xml, origin, "file:///album/lists/") catch {
    InvalidUri(_) => ()
    e => raise e
  } noraise {
    _ => fail("a document needs a filename")
  }
}

///|
test "relative exports recheck the plan and block both new and existing target conflicts" {
  let rules = [("file:///old/music/", "file:///old/archive/")]
  let dest = "file:///old/new.xspf"
  let moves = @xspf.plan_moves_many(audit_source, origin, rules)
  try
    @xspf.relative(audit_source, origin, dest, mappings=rules, expected=[])
  catch {
    PlanMismatch => ()
    e => raise e
  } noraise {
    _ => fail("stale preview")
  }
  try
    @xspf.relative(
      audit_source,
      origin,
      dest,
      mappings=rules,
      expected=moves,
      reject_collisions=true,
    )
  catch {
    InvalidMapping(_) => ()
    e => raise e
  } noraise {
    _ => fail("accepted new collisions")
  }
  try @xspf.relative(audit_source, origin, dest, expected=moves) catch {
    InvalidMapping(_) => ()
    e => raise e
  } noraise {
    _ => fail("unexpected review without a mapping")
  }
  try
    @xspf.relative(audit_source, origin, dest, mappings=[
      ("file:///x/", "file:///y/"),
    ])
  catch {
    NoMatches => ()
    e => raise e
  } noraise {
    _ => fail("empty migration should fail")
  }
}

///|
test "portable export is stable for pinned, empty and identifier-only playlists" {
  let original = @xspf.inspect_playlist(mixed, origin)
  for input in [mixed, @xspf.pin(mixed, origin), @xspf.absolute(mixed, origin)] {
    let portable = @xspf.relative(input, origin, origin)
    let parsed = @xspf.inspect_playlist(portable, origin)
    assert_true(parsed.tracks == original.tracks)
    assert_eq(parsed.base, origin)
  }
  let without =
    #|<playlist version="1" xmlns="http://xspf.org/ns/0/" xml:base="file:///x/"><trackList/></playlist>
  let output = @xspf.relative(without, origin, "file:///lists/out.xspf")
  assert_false(output.contains("xml:base"))
  let xml = one_track("<identifier>../ids/record</identifier>")
  let single = @xspf.relative(xml, origin, "file:///sets/demo.xspf")
  assert_true(
    single.contains("<identifier>file:///old/ids/record</identifier>"),
  )
}
