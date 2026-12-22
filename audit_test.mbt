///|
let audit_source =
  #|<playlist xmlns="http://xspf.org/ns/0/" version="1" xml:base="../">
  #|<trackList>
  #|  <track/>
  #|  <track><identifier>urn:library:4</identifier></track>
  #|  <track><location>archive/a.ogg</location><location>https://radio.test/a</location></track>
  #|  <track xml:base="music/">
  #|    <location>a.ogg</location><location>FILE:/old/music/a.ogg</location>
  #|    <location>live/a.ogg</location>
  #|    <extension application="urn:app"><location>ignore.ogg</location></extension>
  #|  </track>
  #|  <track><location>music/a.ogg</location><location>music/b.ogg</location></track>
  #|</trackList>
  #|</playlist>

///|
test "offline audit distinguishes missing candidates from repeated mirrors" {
  let report = @xspf.audit_playlist(audit_source, origin)
  assert_eq(report.tracks, 5)
  assert_eq(report.locations, 7)
  assert_eq(report.tracks_with_mirrors, 3)
  assert_eq(report.moved_tracks, 0)
  assert_eq(report.moved_locations, 0)
  assert_true(report.mappings.is_empty())
  assert_true(report.collisions.is_empty())
  assert_eq(report.without_locations.length(), 2)
  assert_eq(report.without_locations[0].track, 1)
  assert_eq(report.without_locations[0].identifiers, 0)
  assert_eq(report.without_locations[1].track, 2)
  assert_eq(report.without_locations[1].identifiers, 1)
  assert_eq(report.duplicates.length(), 1)
  let duplicate = report.duplicates[0]
  assert_eq(duplicate.track, 4)
  assert_eq(duplicate.first_mirror, 1)
  assert_eq(duplicate.mirror, 2)
  assert_eq(duplicate.location, "FILE:/old/music/a.ogg")
}

///|
test "audit counts the winning rule, reports unused rules and includes existing destinations" {
  let rules = [
    ("file:///old/music/", "file:///old/archive/"),
    ("file:///unmatched/", "file:///unused/"),
    ("file:///old/music/live/", "file:///live/"),
  ]
  let report = @xspf.audit_playlist(audit_source, origin, mappings=rules)
  assert_eq(report.moved_tracks, 2)
  assert_eq(report.moved_locations, 5)
  assert_eq(
    report.moved_locations,
    @xspf.plan_moves_many(audit_source, origin, rules).length(),
  )
  assert_eq(report.mappings.map(m => m.matches), [4, 0, 1])
  for i, usage in report.mappings {
    assert_eq(usage.source, rules[i].0)
    assert_eq(usage.destination, rules[i].1)
  }
  assert_eq(report.collisions.length(), 1)
  let clash = report.collisions[0]
  assert_eq(clash.destination, "file:///old/archive/a.ogg")
  assert_eq(clash.candidates.map(c => c.track), [3, 4, 4, 5])
  assert_eq(clash.candidates.map(c => c.mirror), [1, 1, 2, 1])
  assert_eq(clash.candidates[0].original, "file:///old/archive/a.ogg")
  assert_eq(clash.candidates[2].original, "FILE:/old/music/a.ogg")
}

///|
test "merges are opt-in errors even if a matching preview was reviewed" {
  let from = "file:///old/music/"
  let to = "file:///old/archive/"
  let plan = @xspf.plan_moves(audit_source, origin, from, to)
  let legacy = @xspf.relocate(audit_source, origin, from, to, expected=plan)
  let tracks = @xspf.inspect_playlist(legacy, origin).tracks
  assert_eq(tracks[2].locations[0], tracks[3].locations[0])
  try
    @xspf.relocate(
      audit_source,
      origin,
      from,
      to,
      expected=plan,
      reject_collisions=true,
    )
  catch {
    InvalidMapping(reason) => assert_true(reason.contains("collision"))
    e => raise e
  } noraise {
    _ => fail("expected collision rejection")
  }
  try
    @xspf.relocate(
      audit_source,
      origin,
      from,
      to,
      expected=[],
      reject_collisions=true,
    )
  catch {
    PlanMismatch => ()
    e => raise e
  } noraise {
    _ => fail("stale preview should be reported first")
  }
}

///|
test "unchanged duplicates, distinct query strings and escaped separators do not cause merges" {
  let source = one_track(
    "<location>../a/x%2Fy.ogg?i=1#part</location>" +
    "<location>file:/old/a/x%2Fy.ogg?i=1#part</location>" +
    "<location>../b/x/y.ogg?i=1#part</location>" +
    "<location>../b/x%2Fy.ogg?i=2#part</location>" +
    "<location>../b/x%2Fy.ogg?i=1#other</location>" +
    "<location>../b/x%2fy.ogg?i=1#part</location>",
  )
  let mapping = [("file:///old/a/", "file:/old/b/")]
  let report = @xspf.audit_playlist(source, origin, mappings=mapping)
  assert_eq(report.duplicates.length(), 1)
  assert_true(report.collisions.is_empty())
  let xml = @xspf.relocate_many(source, origin, mapping, reject_collisions=true)
  assert_eq(@xspf.inspect_playlist(xml, origin).tracks[0].locations.length(), 6)
}

///|
test "multiple merged destinations retain first-appearance order across rules" {
  let source = one_track(
    "<location>../B/b</location><location>../A/a</location>" +
    "<location>../A/b</location><location>../B/a</location>",
  )
  let rules = [
    ("file:///old/A/", "https://media.test/s/"),
    ("file:///old/B/", "HTTPS://MEDIA.test/s/"),
  ]
  let report = @xspf.audit_playlist(source, origin, mappings=rules)
  assert_eq(report.collisions.length(), 2)
  assert_eq(report.collisions[0].destination, "HTTPS://MEDIA.test/s/b")
  assert_eq(report.collisions[0].candidates.map(c => c.mirror), [1, 3])
  assert_eq(report.collisions[1].candidates.map(c => c.mirror), [2, 4])
  assert_eq(report.duplicates.length(), 0)
}

///|
test "empty playlists, no matches and invalid mappings have consistent outcomes" {
  let empty =
    #|<playlist xmlns="http://xspf.org/ns/0/" version="1"><trackList/></playlist>
  let report = @xspf.audit_playlist(empty, origin, mappings=[
    ("file:///a/", "file:///b/"),
  ])
  assert_eq(report.tracks, 0)
  assert_eq(report.locations, 0)
  assert_eq(report.mappings[0].matches, 0)
  assert_true(report.collisions.is_empty())
  try
    @xspf.audit_playlist(empty, origin, mappings=[("file:/A/", "file:///A/")])
  catch {
    InvalidMapping(_) => ()
    e => raise e
  } noraise {
    _ => fail("accepted equivalent directories")
  }
}

///|
test "a set of sibling directories preserves exact spelling, match counts and suffixes" {
  let pairs = Array::makei(1024, i => {
    ("file:///old/d\{i}/", "file:///new/d\{i}/")
  })
  let xml = one_track(
    "<location>../d3/🎵.ogg</location><location>../d300/a</location>" +
    "<location>../d3000/b</location><location>../d1023/c#end</location>",
  )
  let report = @xspf.audit_playlist(xml, origin, mappings=pairs)
  assert_eq(report.moved_locations, 3)
  assert_eq(report.mappings[3].matches, 1)
  assert_eq(report.mappings[300].matches, 1)
  assert_eq(report.mappings[1023].matches, 1)
  assert_eq(@xspf.plan_moves_many(xml, origin, pairs).map(m => m.destination), [
    "file:///new/d3/🎵.ogg", "file:///new/d300/a", "file:///new/d1023/c#end",
  ])
}

///|
test "sparse moves count the actual occupant but exclude an address moving away" {
  let input = one_track(
    "<location>file:/dst/a</location>" +
    "<location>file:///old/a</location>" +
    "<location>file:///dst/b</location>" +
    "<location>file:///old/b</location>" +
    "<location>https://radio.test/live</location>",
  )
  let incoming = ("file:///old/", "file:///dst/")
  let outgoing = ("file:///dst/", "file:///next/")
  let before = @xspf.audit_playlist(input, origin, mappings=[incoming])
  assert_eq(before.collisions.map(c => c.destination), [
    "file:///dst/a", "file:///dst/b",
  ])
  let after = @xspf.audit_playlist(input, origin, mappings=[outgoing, incoming])
  assert_eq(after.moved_locations, 4)
  assert_true(after.collisions.is_empty())
  let swapped = @xspf.audit_playlist(input, origin, mappings=[
    incoming,
    ("file:///dst/", "file:///old/"),
  ])
  assert_true(swapped.collisions.is_empty())
}
