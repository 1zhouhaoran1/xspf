///|
test "insert a root base without serializing metadata, CDATA or extension content" {
  let original =
    #|<?xml version="1.0"?>
    #|<!-- 🎵 --> <playlist xmlns="http://xspf.org/ns/0/" version="1">
    #|<trackList><track><location><![CDATA[../c.ogg]]></location></track></trackList>
    #|<extension application="urn:custom"><n:t xmlns:n="urn:other" v="&amp;">abc</n:t></extension></playlist>
  let out = @xspf.pin(original, "file:///music/lists/set.xspf")
  assert_eq(
    out,
    original.replace(
      old="<playlist ",
      new="<playlist xml:base=\"file:///music/lists/set.xspf\" ",
    ),
  )
  assert_eq(@xspf.pin(out, "file:///tmp/set.xspf"), out)
  assert_eq(
    @xspf.inspect_playlist(out, "file:///new/home/a.xspf").tracks[0].locations,
    ["file:///music/c.ogg"],
  )
}

///|
test "replace a single-quoted relative base and escape ampersands" {
  let original =
    #|<p:playlist xmlns:p='http://xspf.org/ns/0/' version='1' xml:base='../a&amp;b/'><p:trackList/></p:playlist>
  let out = @xspf.pin(original, "https://files.example/lists/live.xspf")
  assert_eq(
    out,
    original.replace(old="../a&amp;b/", new="https://files.example/a&amp;b/"),
  )
}
