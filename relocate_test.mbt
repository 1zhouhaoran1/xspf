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

///|
test "keep lexical entities, CDATA and processing instructions when the URI already matches" {
  let xml =
    #|<playlist version='1' xml:base='https://media.example/Jazz&#38;Blues/' xmlns='http://xspf.org/ns/0/'>
    #|  <trackList><track>
    #|    <location><![CDATA[https://media.example/one?x=1&y=2]]></location>
    #|    <location>file:///music/&#x41;<?player keep?>.ogg</location>
    #|  </track></trackList>
    #|</playlist>
  assert_eq(@xspf.pin(xml, origin), xml)
  assert_eq(@xspf.absolute(xml, origin), xml)
  let moved = @xspf.relocate(xml, origin, "file:///music/", "file:///new/")
  assert_eq(
    moved,
    xml.replace(
      old="file:///music/&#x41;<?player keep?>.ogg",
      new="file:///new/A.ogg<?player keep?>",
    ),
  )
}
