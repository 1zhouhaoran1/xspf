///|
test "verification rejects overlapping edits, broken XML and silent metadata changes" {
  let source =
    #|<playlist xmlns="http://xspf.org/ns/0/" version="1" xml:base="file:///set.xspf">
    #|<trackList><track><title>Old</title></track></trackList></playlist>
  let parsed = inspect_playlist(source, "file:///set.xspf")
  let i = source.find("Old").unwrap()
  let change = Edit::{ start: i, end: i + 3, value: "New", }
  for
    edits in [
      [change],
      [change, change],
      [{ start: i, end: i + 3, value: "<", }],
    ] {
    try apply_edits(source, edits, parsed) catch {
      VerificationFailed => ()
      error => raise error
    } noraise {
      _ => fail("unexpectedly verified invalid edits")
    }
  }
}

///|
test "relative verification rejects an edited cover even if all playback locations agree" {
  let source =
    #|<playlist xmlns="http://xspf.org/ns/0/" version="1">
    #|<image>cover.jpg</image><trackList><track><location>a.ogg</location></track></trackList></playlist>
  let details = Details::new()
  let parsed = scan(source, "file:///lists/set.xspf", details~)
  assert_eq(details.fields[(0, "image")], ["file:///lists/cover.jpg"])
  let start = source.find("cover.jpg").unwrap()
  let change = Edit::{ start, end: start + 9, value: "wrong.png", }
  try apply_edits(source, [change], parsed, details~) catch {
    VerificationFailed => ()
    e => raise e
  } noraise {
    _ => fail("changed cover was accepted")
  }
}
