///|
/// moonurl splits a reference into its components. Check the spelling too,
/// before resolving it or treating a Windows drive letter as a URI scheme.
fn decode_uri(text : String, label : String) -> @moonurl.Url raise XspfError {
  for c in text {
    if c == '\\' {
      raise InvalidUri(
        "use a URI with forward slashes in \{label}, e.g. file:///C:/Music/",
      )
    }
    guard c.to_int() > 32 && !"<>\"\u007f{}|^\u0060".contains_char(c) else {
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
  if uri.port is Some(port) {
    // Check the source digits too. A very long decimal port can wrap in
    // the URL library before it reaches this range check.
    let start = uri.scheme.map_or(2, s => s.length() + 3)
    let rest = text[start:]
    let end = rest.find_by(c => c is ('/' | '?' | '#')).unwrap_or(rest.length())
    guard rest[:end].rev_split_once(":") is Some((_, digits)) &&
      digits.trim_start(chars="0").length() <= 5 &&
      port >= 0 &&
      port <= 65535 else {
      raise InvalidUri("port outside 0..65535 in \{label}")
    }
  }
  if uri.scheme is Some(s) &&
    s.length() == 1 &&
    uri.host is None &&
    uri.path.has_prefix("/") {
    raise InvalidUri("use file:///C:/... for a drive path in \{label}")
  }
  if missing_http_host(uri) {
    raise InvalidUri("missing HTTP host in \{label}")
  }
  if uri.fragment is Some(f) && f.contains_char('#') {
    raise InvalidUri("encode a literal # as %23 in \{label}")
  }
  uri
}

///|
fn missing_http_host(uri : @moonurl.Url) -> Bool {
  uri.scheme is Some(s) &&
  s.to_lower() is ("http" | "https") &&
  uri.host is (None | Some(""))
}

///|
fn local_file_path(uri : @moonurl.Url) -> Bool {
  uri.scheme is Some(s) &&
  s.to_lower() == "file" &&
  uri.host is None &&
  uri.path.has_prefix("/")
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
  let resolved = base.resolve(parsed)
  if missing_http_host(resolved) {
    raise invalid(pos, "missing HTTP host in \{label}")
  }
  resolved
}

///|
fn directory(text : String) -> @moonurl.Url raise XspfError {
  let uri = decode_uri(text, "directory URI")
  guard uri.is_absolute() &&
    uri.query is None &&
    (uri.host is Some(_) || local_file_path(uri)) &&
    uri.path.has_prefix("/") &&
    uri.path.has_suffix("/") else {
    raise InvalidMapping(
      "expected an absolute directory URI ending with / without query or fragment",
    )
  }
  for part in uri.path.split("/") {
    guard !(@moonurl.normalize_escapes(part) is ("." | "..")) else {
      raise InvalidMapping("normalize directory URI dot segments first")
    }
  }
  uri
}
