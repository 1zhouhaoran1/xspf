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
