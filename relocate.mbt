///|
fn escape_attribute(value : String) -> String {
  value
  .replace_all(old="&", new="&amp;")
  .replace_all(old="'", new="&apos;")
  .replace_all(old="\"", new="&quot;")
  .replace_all(old="<", new="&lt;")
  .replace_all(old=">", new="&gt;")
}

///|
/// Give the root an absolute base. Nested relative bases inherit the same value
/// at the destination, and opaque extension elements remain byte-for-byte intact.
pub fn pin(source : String, document_uri : String) -> String raise {
  let before = inspect_playlist(source, document_uri)
  let reader = @xml.NamespaceReader::from_string(source)
  while !reader.is_eof() {
    let event = reader.read_event()
    match event.kind {
      Start(node) => {
        let escaped = escape_attribute(before.base)
        let mut pos = event.span.start.offset +
          1 +
          node.name.qualified_name.length()
        let mut end = pos
        let mut replacement = " xml:base=\"\{escaped}\""
        for attr in node.attributes {
          if attr.name.namespace_uri == Some(xml_ns) &&
            attr.name.local_name == "base" {
            pos = attr.value_span.start.offset
            end = attr.value_span.end.offset
            replacement = escaped
            break
          }
        }
        let output = source[:pos].to_owned() +
          replacement +
          source[end:].to_owned()
        let after = inspect_playlist(output, "file:///relocated/playlist.xspf")
        guard ToJson::to_json(before) == ToJson::to_json(after) else {
          fail("relocation would change the resolved playlist")
        }
        return output
      }
      Eof => break
      _ => continue
    }
  }
  fail("missing playlist element")
}
