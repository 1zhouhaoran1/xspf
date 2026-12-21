///|
/// moonurl splits a reference into its components. Check the spelling too,
/// before resolving it or treating a Windows drive letter as a URI scheme.
fn decode_uri(text : String, label : String) -> @moonurl.Url raise XspfError {
  for c in text {
    guard c.to_int() > 32 && !"<>\\\"\u007f{}|^".contains_char(c) else {
      raise InvalidUri("\{label} needs an escaped URI (use %20 for spaces)")
    }
  }
  for suffix in text.split("%").drop(1) {
    guard suffix is [hi, lo, ..] &&
      hi.is_ascii_hexdigit() &&
      lo.is_ascii_hexdigit() else {
      raise InvalidUri("\{label} needs two hexadecimal digits after %")
    }
  }
  let uri = @moonurl.Url::decode(text) catch {
    _ => raise InvalidUri("invalid host or port in \{label}")
  }
  if uri.scheme is Some(s) &&
    s.length() == 1 &&
    uri.host is None &&
    uri.path.has_prefix("/") {
    raise InvalidUri("use file:///C:/... for a drive path in \{label}")
  }
  if uri.scheme is Some(s) &&
    s.to_lower() is ("http" | "https") &&
    uri.host is (None | Some("")) {
    raise InvalidUri("missing HTTP host in \{label}")
  }
  if uri.fragment is Some(f) && f.contains_char('#') {
    raise InvalidUri("encode a literal # as %23 in \{label}")
  }
  uri
}

///|
fn document_base(text : String) -> @moonurl.Url raise XspfError {
  let uri = decode_uri(text, "document URI")
  let path = @moonurl.remove_dots(uri.path)
  guard uri.is_absolute() && path.has_prefix("/") && !path.has_suffix("/") else {
    raise InvalidUri(
      "use an absolute playlist URI with a filename and no fragment",
    )
  }
  { ..uri, path, }
}

///|
fn resolve(
  base : @moonurl.Url,
  reference : String,
  pos : @xml.SourcePosition,
  label : String,
) -> @moonurl.Url raise XspfError {
  // Accept legacy XML with spaces while emitting a usable playback URI.
  let text = reference.replace_all(old=" ", new="%20")
  let parsed = decode_uri(text, label) catch {
    InvalidUri(reason) => raise invalid(pos, reason)
    e => raise e
  }
  base.resolve(parsed)
}

///|
fn directory(text : String) -> @moonurl.Url raise XspfError {
  let uri = decode_uri(text, "directory URI")
  guard uri.is_absolute() &&
    uri.query is None &&
    uri.host is Some(_) &&
    uri.path.has_prefix("/") &&
    uri.path.has_suffix("/") else {
    raise InvalidMapping(
      "expected an absolute directory URI ending with / without query or fragment",
    )
  }
  for part in uri.path.split("/") {
    guard part != "." && part != ".." else {
      raise InvalidMapping("normalize directory URI dot segments first")
    }
  }
  uri
}
