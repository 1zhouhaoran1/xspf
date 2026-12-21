///|
let libraries =
  #|<playlist xmlns="http://xspf.org/ns/0/" version="1" xml:base="../">
  #|<trackList>
  #|  <track><identifier>urn:missing:1</identifier></track>
  #|  <track>
  #|    <location>HTTPS://Radio.Example/live</location>
  #|    <location>music/live/set%2Fone.ogg?x=1&amp;t=3#intro</location>
  #|    <location>music/other.ogg</location>
  #|    <identifier>music/id</identifier>
  #|  </track>
  #|  <track><location>archive/old.flac</location><location>music-old/keep.flac</location></track>
  #|</trackList></playlist>

///|
test "longest directory wins, destinations never become inputs, order follows the playlist" {
  let root = ("file:///old/music/", "file:///old/archive/")
  let live = ("file:///old/music/live/", "https://CDN.example/concerts/")
  let archive = ("file:///old/archive/", "file:///offline/")
  let moves = @xspf.plan_moves_many(libraries, origin, [root, live, archive])
  assert_true(
    moves == @xspf.plan_moves_many(libraries, origin, [archive, live, root]),
  )
  assert_eq(moves.length(), 3)
  assert_eq(moves[0].track, 2)
  assert_eq(moves[0].mirror, 2)
  assert_eq(
    moves[0].destination,
    "https://CDN.example/concerts/set%2Fone.ogg?x=1&t=3#intro",
  )
  assert_eq(moves[1].track, 2)
  assert_eq(moves[1].mirror, 3)
  assert_eq(moves[1].destination, "file:///old/archive/other.ogg")
  assert_eq(moves[2].track, 3)
  assert_eq(moves[2].mirror, 1)
  assert_eq(moves[2].destination, "file:///offline/old.flac")
  let output = @xspf.relocate_many(
    libraries,
    origin,
    [archive, root, live],
    expected=moves,
  )
  let result = @xspf.inspect_playlist(output, "file:///new/list.xspf")
  assert_eq(result.tracks[1].locations, [
    "HTTPS://Radio.Example/live",
    moves[0].destination,
    moves[1].destination,
  ])
  assert_eq(result.tracks[1].identifiers, ["file:///old/music/id"])
  assert_eq(result.tracks[2].locations, [
    moves[2].destination,
    "file:///old/music-old/keep.flac",
  ])
}

///|
test "case folding applies to host and scheme only, including in duplicate checks" {
  let from = "https://radio.example/"
  let to = "file:///backup/"
  let moves = @xspf.plan_moves(libraries, origin, from, to)
  assert_eq(moves.length(), 1)
  assert_eq(moves[0].original, "HTTPS://Radio.Example/live")
  assert_eq(moves[0].destination, "file:///backup/live")
  assert_true(
    @xspf.plan_moves(libraries, origin, "file:///old/Music/", to).is_empty(),
  )
  for
    mappings in [
      [],
      [(from, to), ("HTTPS://Radio.Example/", "file:///other/")],
      [(from, "https://RADIO.example/")],
    ] {
    try @xspf.plan_moves_many(libraries, origin, mappings) catch {
      InvalidMapping(_) => ()
      e => raise e
    } noraise {
      _ => fail("expected invalid mappings")
    }
  }
}

///|
test "a reviewed plan detects changed, missing, additional and reordered matches" {
  let from = "file:///old/music/"
  let to = "file:///new/"
  let reviewed = @xspf.plan_moves(libraries, origin, from, to)
  let plain = @xspf.relocate(libraries, origin, from, to)
  assert_eq(
    @xspf.relocate(libraries, origin, from, to, expected=reviewed),
    plain,
  )
  for
    changed in [
      libraries.replace(old="other.ogg", new="revised.ogg"),
      libraries.replace(old="music/other.ogg", new="missing/other.ogg"),
      libraries.replace(old="archive/old.flac", new="music/new.flac"),
      libraries.replace(old="<trackList>", new="<trackList><track/>"),
      libraries
      .replace(old="music/", new="archive/")
      .replace(old="music/", new="archive/"),
    ] {
    try @xspf.relocate(changed, origin, from, to, expected=reviewed) catch {
      PlanMismatch => ()
      e => raise e
    } noraise {
      _ => fail("accepted a stale preview")
    }
  }
  for plan in [[], [reviewed[1], reviewed[0]]] {
    try @xspf.relocate(libraries, origin, from, to, expected=plan) catch {
      PlanMismatch => ()
      e => raise e
    } noraise {
      _ => fail("accepted a partial or reordered plan")
    }
  }
}

///|
test "single and multi mapping agree for missing sources" {
  let pair = ("file:///missing/", "file:///new/")
  assert_true(@xspf.plan_moves_many(libraries, origin, [pair]).is_empty())
  try @xspf.relocate_many(libraries, origin, [pair], expected=[]) catch {
    NoMatches => ()
    e => raise e
  } noraise {
    _ => fail("expected no matches")
  }
}

///|
test "local file URI forms match without broadening to UNC, path case or encoded slashes" {
  let source = one_track(
    "<location>file:/C:/Music/a%2Fb.ogg?title=A%20B#P</location>" +
    "<location>file:///C:/Music/b.ogg</location>" +
    "<location>file://server/C:/Music/b.ogg</location>" +
    "<location>file:///C:/music/b.ogg</location>" +
    "<location>file:///C:/Music%2Fb.ogg</location>",
  )
  let from = "file:///C:/Music/"
  let to = "file:/D:/New/"
  let moves = @xspf.plan_moves(source, origin, from, to)
  assert_eq(moves.length(), 2)
  assert_eq(moves[0].original, "file:/C:/Music/a%2Fb.ogg?title=A%20B#P")
  assert_eq(moves[0].destination, to + "a%2Fb.ogg?title=A%20B#P")
  let xml = @xspf.relocate(
    source,
    origin,
    "FILE:/C:/Music/",
    to,
    expected=moves,
  )
  let tracks = @xspf.inspect_playlist(xml, origin).tracks
  assert_eq(tracks[0].locations, [
    moves[0].destination,
    to + "b.ogg",
    "file://server/C:/Music/b.ogg",
    "file:///C:/music/b.ogg",
    "file:///C:/Music%2Fb.ogg",
  ])
  assert_eq(
    @xspf.plan_moves(source, origin, "file://SERVER/C:/Music/", to)[0].mirror,
    3,
  )
}

///|
test "network ports, IPv6 literals and encoded directory boundaries" {
  let source = one_track(
    "<location>https://[2001:db8::1]:8443/Media/A.flac</location>" +
    "<location>//[2001:db8::1]:8444/Media/B.flac</location>",
  )
  let doc = "https://host.example/list.xspf"
  let from = "https://[2001:DB8::1]:8443/Media/"
  let moves = @xspf.plan_moves(source, doc, from, "file:///home/")
  assert_eq(moves.length(), 1)
  assert_eq(moves[0].destination, "file:///home/A.flac")
  for
    target in [
      "file:///a/%2E/", "file:///a/.%2e/x/", "file:///a/%2e%2e/x/", "https://example.org:65536/music/",
      "https://example.org:4294967303/music/",
    ] {
    assert_true(
      (Some(@xspf.plan_moves(source, doc, from, target)) catch { _ => None })
      is None,
    )
  }
  let bad = one_track("<location>///no-host.mp3</location>")
  assert_true((Some(@xspf.absolute(bad, doc)) catch { _ => None }) is None)
}

///|
test "review checks the proposed moves while preserving unrelated edits" {
  let from = "file:///old/music/"
  let to = "file:///new/"
  let reviewed = @xspf.plan_moves(libraries, origin, from, to)
  let changed = libraries
    .replace(old="<trackList>", new="<title>Updated</title><trackList>")
    .replace(old="Radio.Example/live", new="Radio.Example/new-stream")
  let output = @xspf.relocate(changed, origin, from, to, expected=reviewed)
  let result = @xspf.inspect_playlist(output, "file:///elsewhere/set.xspf")
  assert_eq(result.title, Some("Updated"))
  assert_eq(result.tracks[1].locations[0], "HTTPS://Radio.Example/new-stream")
  assert_eq(result.tracks[1].locations[1], reviewed[0].destination)
  try
    @xspf.relocate(
      changed,
      origin,
      from,
      "file:///different/",
      expected=reviewed,
    )
  catch {
    PlanMismatch => ()
    e => raise e
  } noraise {
    _ => fail("accepted a different destination from the one reviewed")
  }
}
