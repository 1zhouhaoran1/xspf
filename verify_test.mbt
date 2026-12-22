///|
let detailed =
  #|<playlist version="1" xmlns="http://xspf.org/ns/0/" xml:base="../">
  #|  <title>Session</title><creator>DJ</creator>
  #|  <annotation>First take</annotation><date>2026-05-04T12:00:00Z</date>
  #|  <image>art/cover.jpg</image>
  #|  <attribution><identifier>urn:list:1</identifier><location>list.xspf</location></attribution>
  #|  <link rel="urn:credit">credits.txt</link><meta rel="urn:edition">A</meta>
  #|  <extension application="urn:player"><opaque>hidden</opaque></extension>
  #|  <trackList><track>
  #|    <location>music/a.ogg</location><location>https://radio.example/a.ogg</location>
  #|    <identifier>ids/1</identifier><identifier>urn:piece:2</identifier>
  #|    <title>One</title><creator>Artist</creator><album>Record</album>
  #|    <annotation>Encore</annotation><info>notes</info><image>art/a.jpg</image>
  #|    <trackNum>01</trackNum><duration>9223372036854775807</duration>
  #|    <extension application="urn:player"><title>inside</title></extension>
  #|    <extension application="urn:other"/>
  #|  </track><track><identifier>urn:missing:1</identifier></track></trackList>
  #|</playlist>

///|
test "verify both stored and portable exports, comparing resolved locations rather than bases" {
  let new_uri = "file:///other/lists/copy.xspf"
  let pinned = @xspf.pin(detailed, origin)
  let absolute = @xspf.absolute(detailed, origin)
  let portable = @xspf.relative(detailed, origin, new_uri)
  for xml in [pinned, absolute, portable] {
    let report = @xspf.verify_export(detailed, origin, xml, new_uri)
    assert_true(report.matches)
    assert_true(report.differences.is_empty())
    assert_eq(report.expected_tracks, 2)
    assert_eq(report.actual_tracks, 2)
    assert_eq(report.expected_locations, 2)
    assert_eq(report.actual_locations, 2)
  }
  let restyled = absolute
    .replace(old="file:///old/music/a.ogg", new="file:/old/music/a.ogg")
    .replace(old="https://radio.example", new="HTTPS://RADIO.EXAMPLE")
    .replace(old="<trackNum>01", new="<trackNum>1")
    .replace(old="<title>One</title>", new="<title><![CDATA[One]]></title>")
  assert_true(@xspf.verify_export(detailed, origin, restyled, new_uri).matches)
}

///|
test "verify a reviewed multi-directory migration at a specified destination" {
  let rules = [
    ("file:///old/music/", "file:///backup/audio/"),
    ("https://radio.example/", "https://backup.example/streams/"),
  ]
  let plan = @xspf.plan_moves_many(detailed, origin, rules)
  let new_uri = "file:///backup/lists/copy.xspf"
  for
    xml in [
      @xspf.relocate_many(detailed, origin, rules),
      @xspf.relative(detailed, origin, new_uri, mappings=rules),
    ] {
    let report = @xspf.verify_export(
      detailed,
      origin,
      xml,
      new_uri,
      mappings=rules,
      expected=plan,
    )
    assert_true(report.matches)
    assert_false(@xspf.verify_export(detailed, origin, xml, new_uri).matches)
  }
  let portable = @xspf.relative(detailed, origin, new_uri, mappings=rules)
  let wrong = @xspf.verify_export(
    detailed,
    origin,
    portable,
    "file:///wrong/lists/copy.xspf",
    mappings=rules,
  )
  assert_false(wrong.matches)
  assert_eq(wrong.differences.length(), 1)
  let diff = wrong.differences[0]
  assert_eq(diff.field, "location")
  assert_eq(diff.kind, "changed")
  assert_eq(diff.track, Some(1))
  assert_eq(diff.index, Some(1))
  assert_eq(diff.expected, Some("file:///backup/audio/a.ogg"))
  assert_eq(diff.actual, Some("file:///wrong/audio/a.ogg"))
}

///|
test "the preview guard applies before comparing an exported file" {
  let pairs = [("file:///old/music/", "file:///backup/")]
  try
    @xspf.verify_export(detailed, origin, "<invalid", origin, mappings=pairs, expected=[])
  catch {
    PlanMismatch => ()
    e => raise e
  } noraise {
    _ => fail("stale preview was not rejected")
  }
  try
    @xspf.verify_export(detailed, origin, detailed, origin, expected=[])
  catch {
    InvalidMapping(_) => ()
    e => raise e
  } noraise {
    _ => fail("preview without a mapping")
  }
  try @xspf.verify_export(detailed, origin, "<wrong/>", origin) catch {
    InvalidPlaylist(line=1, reason~, ..) =>
      assert_true(reason.contains("exported playlist"))
    e => raise e
  } noraise {
    _ => fail("malformed export")
  }
}

///|
test "report ordered additions, removals, metadata changes and exact decimal durations" {
  let changed = detailed
    .replace(old="<title>Session</title>", new="<title>New</title>")
    .replace(old="<creator>Artist</creator>", new="")
    .replace(old="<album>Record</album>", new="<album>B</album>")
    .replace(old="<trackNum>01", new="<trackNum>02")
    .replace(old="9223372036854775807", new="9223372036854775806")
    .replace(old="<location>https://radio.example/a.ogg</location>", new="")
    .replace(
      old="</identifier>\n    <title>One",
      new="</identifier><identifier>urn:new</identifier>\n    <title>One",
    )
  let report = @xspf.verify_export(detailed, origin, changed, origin)
  assert_false(report.matches)
  assert_eq(report.actual_locations, 1)
  let diffs = report.differences
  assert_eq(diffs.map(d => d.field), [
    "title", "creator", "album", "track_num", "duration_ms", "location", "identifier",
  ])
  assert_eq(diffs[0].track, None)
  assert_eq(diffs[1].kind, "removed")
  assert_eq(diffs[1].actual, None)
  assert_eq(diffs[1].expected, Some("Artist"))
  assert_eq(diffs[3].actual, Some("2"))
  assert_eq(diffs[4].expected, Some("9223372036854775807"))
  assert_eq(diffs[4].actual, Some("9223372036854775806"))
  assert_eq(diffs[5].index, Some(2))
  assert_eq(diffs[6].index, Some(3))
  assert_eq(diffs[6].kind, "added")
  assert_eq(diffs[6].track, Some(1))
}

///|
test "detect reordering, a missing track and changes in URI case and escapes" {
  let before = one_track(
    "<location>audio/a%2fb</location><location>audio/b</location>",
  )
  let after = one_track(
    "<location>audio/b</location><location>audio/a%2fb</location>",
  )
  let reversed = @xspf.verify_export(before, origin, after, origin)
  assert_eq(reversed.differences.map(d => d.index), [Some(1), Some(2)])
  let changed = before.replace(old="a%2fb", new="a%2Fb")
  assert_false(@xspf.verify_export(before, origin, changed, origin).matches)
  let fewer = detailed.replace(
    old="<track><identifier>urn:missing:1</identifier></track>",
    new="",
  )
  let report = @xspf.verify_export(detailed, origin, fewer, origin)
  assert_eq(report.actual_tracks, 1)
  assert_eq(report.differences.length(), 1)
  assert_eq(report.differences[0].field, "tracks")
}

///|
test "compare ancillary fields, repeated attribution order and per-track extension XML" {
  for
    example in [
      ("First take", "Second take", "annotation", None),
      ("2026-05-04", "2026-05-05", "date", None),
      ("art/cover.jpg", "art/other.jpg", "image", None),
      ("<info>notes</info>", "<info>changed</info>", "info", Some(1)),
      ("urn:credit", "urn:author", "link.rel", None),
      ("credits.txt", "credits.html", "link", None),
      ("urn:edition", "urn:release", "meta.rel", None),
      (">A</meta>", ">B</meta>", "meta", None),
      ("Encore", "Edit", "annotation", Some(1)),
      ("hidden", "new payload", "extension", None),
      ("inside", " inside ", "extension", Some(1)),
      ("<extension application=\"urn:other\"/>", "", "extension", Some(1)),
    ] {
    let changed = detailed.replace(old=example.0, new=example.1)
    let diff = @xspf.verify_export(detailed, origin, changed, origin).differences
    assert_eq(diff.length(), 1)
    assert_eq(diff[0].field, example.2)
    assert_eq(diff[0].track, example.3)
    if example.2 == "extension" {
      assert_eq(diff[0].expected, None)
      assert_eq(diff[0].actual, None)
    }
  }
  let reordered = detailed.replace(
    old="<identifier>urn:list:1</identifier><location>list.xspf</location>",
    new="<location>list.xspf</location><identifier>urn:list:1</identifier>",
  )
  let changes = @xspf.verify_export(detailed, origin, reordered, origin).differences
  assert_eq(changes.map(d => d.field), [
    "attribution.order", "attribution.order",
  ])
}

///|
test "added fields and opaque extensions report their positions without disclosing payloads" {
  let before = one_track("")
  let after = one_track(
    "<image>poster.png</image><extension application=\"urn:app\"><other>secret</other></extension>",
  )
  let changes = @xspf.verify_export(before, origin, after, origin).differences
  assert_eq(changes.map(d => d.field), ["image", "extension"])
  assert_eq(changes[1].kind, "added")
  assert_eq(changes[1].track, Some(1))
  assert_eq(changes[1].index, Some(1))
  assert_false(ToJson::to_json(changes).stringify().contains("secret"))
}

///|
test "bad destination addresses identify the exported playlist in diagnostics" {
  try
    @xspf.verify_export(detailed, origin, detailed, "folder/output.xspf")
  catch {
    InvalidUri(reason) => assert_true(reason.has_prefix("exported playlist:"))
    e => raise e
  } noraise {
    _ => fail("relative destination URI was accepted")
  }
  assert_eq(@xspf.InvalidUri("bad location").to_string(), "bad location")
  assert_eq(@xspf.InvalidMapping("bad mapping").to_string(), "bad mapping")
  assert_true(@xspf.PlanMismatch.to_string().contains("reviewed plan"))
  assert_true(@xspf.VerificationFailed.to_string().contains("verify"))
  assert_eq(@xspf.NoMatches.to_string(), "no matching media locations")
}

///|
test "whitespace before a base, empty optional metadata and non-web URI schemes" {
  let input = "<playlist xmlns='http://xspf.org/ns/0/' version='1'\r\n" +
    "\txml:base='../music/'><image/><trackList><track><location>a.ogg</location>" +
    "<image>  </image></track></trackList></playlist>"
  let source = "ftp://example.test/lists/music.xspf"
  let destination = "ftp://example.test/music/index.xspf"
  let result = @xspf.relative(input, source, destination)
  assert_false(result.contains("xml:base"))
  assert_true(
    result.contains("<location>ftp://example.test/music/a.ogg</location>"),
  )
  assert_true(result.contains("<image>  </image>"))
  assert_true(@xspf.verify_export(input, source, result, destination).matches)
  let extra = result.replace(old="<image/>", new="<image>poster.jpg</image>")
  let diff = @xspf.verify_export(input, source, extra, destination).differences
  assert_eq(diff.length(), 1)
  assert_eq(diff[0].expected, Some(""))
  assert_eq(diff[0].actual, Some("ftp://example.test/music/poster.jpg"))
}
