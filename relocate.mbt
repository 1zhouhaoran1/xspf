///|
priv struct Edit {
  start : Int32
  end : Int32
  value : String
}

///|
priv struct MediaSpan {
  track : Int32
  mirror : Int32
  text : String
  segments : Array[(Int32, Int32)]
}

///|
priv struct Capture {
  edits : Array[Edit]
  media : Array[MediaSpan]
}

///|
fn escape_xml(value : String) -> String {
  value
  .replace_all(old="&", new="&amp;")
  .replace_all(old="<", new="&lt;")
  .replace_all(old=">", new="&gt;")
}

///|
fn root_edit(
  node : @xml.NamespaceElement,
  offset : Int32,
  base : String,
) -> Edit {
  let escaped = escape_xml(base)
    .replace_all(old="'", new="&apos;")
    .replace_all(old="\"", new="&quot;")
  for attr in node.attributes {
    if attr.name.namespace_uri == Some(xml_ns) && attr.name.local_name == "base" {
      return {
        start: attr.value_span.start.offset,
        end: attr.value_span.end.offset,
        value: escaped,
      }
    }
  }
  let pos = offset + 1 + node.name.qualified_name.length()
  { start: pos, end: pos, value: " xml:base=\"\{escaped}\"", }
}

///|
/// Reparse at an unrelated destination. Any unexpected change of URI, order,
/// identifier, title or duration makes the whole operation fail.
fn apply_edits(
  source : String,
  edits : Array[Edit],
  expected : Playlist,
) -> String raise {
  let out = StringBuilder()
  let mut cursor = 0
  for edit in edits {
    guard cursor <= edit.start &&
      edit.start <= edit.end &&
      edit.end <= source.length() else {
      fail("overlapping or invalid XML edit")
    }
    out.write_stringview(source[cursor:edit.start])
    out.write_string(edit.value)
    cursor = edit.end
  }
  out.write_stringview(source[cursor:])
  let output = out.to_string()
  let after = inspect_playlist(output, "file:///relocated/playlist.xspf")
  guard ToJson::to_json(expected) == ToJson::to_json(after) else {
    fail("relocation would change the resolved playlist")
  }
  output
}

///|
/// Pin the root base, leaving even relative media references as written.
pub fn pin(source : String, document_uri : String) -> String raise {
  let plan = Capture::{ edits: [], media: [], }
  let parsed = scan(source, document_uri, capture=plan)
  apply_edits(source, plan.edits, parsed)
}

///|
/// Mapping uses complete directory URI prefixes. Reject query strings,
/// fragments, ambiguous dot segments and unescaped separators in inputs.
fn directory(uri : String) -> String raise {
  let parsed = @moonurl.Url::decode(uri)
  guard parsed.is_absolute() &&
    parsed.query is None &&
    parsed.host is Some(_) &&
    parsed.path.has_prefix("/") &&
    parsed.path.has_suffix("/") else {
    fail(
      "expected an absolute directory URI ending with / without query or fragment",
    )
  }
  for c in uri {
    guard c.to_int() > 32 && !"<>\u007f\\\"".contains_char(c) else {
      fail("encode special characters in the directory URI")
    }
  }
  for suffix in uri.split("%").drop(1) {
    guard suffix is [hi, lo, ..] &&
      hi.is_ascii_hexdigit() &&
      lo.is_ascii_hexdigit() else {
      fail("expected two hexadecimal digits after % in the directory URI")
    }
  }
  for part in parsed.path.split("/") {
    guard part != "." && part != ".." else {
      fail("normalize directory URI dot segments first")
    }
  }
  parsed.encode()
}

///|
/// Track and mirror are one-based positions in the original playlist.
#derive(ToJson)
pub struct Move {
  track : Int32
  mirror : Int32
  original : String
  destination : String
}

///|
fn transform(
  source : String,
  document_uri : String,
  mapping : (String, String)?,
  preview : Bool,
) -> (String, Array[Move]) raise {
  let plan = Capture::{ edits: [], media: [], }
  let parsed = scan(source, document_uri, capture=plan)
  let moves = []
  for item in plan.media {
    let track = parsed.tracks[item.track]
    let uri = track.locations[item.mirror]
    let mut target = uri
    if mapping is Some((from, to)) && uri.strip_prefix(from) is Some(rest) {
      target = to + rest.to_owned()
      moves.push(Move::{
        track: item.track + 1,
        mirror: item.mirror + 1,
        original: uri,
        destination: target,
      })
    }
    if preview || target == item.text {
      continue
    }
    guard !item.segments.is_empty() else { fail("empty XML location") }
    // Preserve comments and processing instructions between text/CDATA spans.
    for i, segment in item.segments {
      let value = if i == 0 { escape_xml(target) } else { "" }
      plan.edits.push({ start: segment.0, end: segment.1, value, })
    }
    track.locations[item.mirror] = target
  }
  if preview {
    return ("", moves)
  }
  if mapping is Some(_) && moves.is_empty() {
    fail("no matching media locations")
  }
  (apply_edits(source, plan.edits, parsed), moves)
}

///|
fn mapping(old_dir : String, new_dir : String) -> (String, String) raise {
  let from = directory(old_dir)
  let to = directory(new_dir)
  guard from != to else { fail("use two distinct directory URIs") }
  (from, to)
}

///|
/// Show which track locations would move, excluding unrelated backup sources.
pub fn plan_moves(
  source : String,
  document_uri : String,
  old_dir : String,
  new_dir : String,
) -> Array[Move] raise {
  transform(source, document_uri, Some(mapping(old_dir, new_dir)), true).1
}

///|
/// Materialize each playback location for clients that ignore xml:base.
pub fn absolute(source : String, document_uri : String) -> String raise {
  transform(source, document_uri, None, false).0
}

///|
/// Emit portable absolute locations and move matches to a different library.
pub fn relocate(
  source : String,
  document_uri : String,
  old_dir : String,
  new_dir : String,
) -> String raise {
  transform(source, document_uri, Some(mapping(old_dir, new_dir)), false).0
}
