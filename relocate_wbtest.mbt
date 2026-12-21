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
