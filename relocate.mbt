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
) -> Edit? {
  let escaped = escape_xml(base)
    .replace_all(old="'", new="&apos;")
    .replace_all(old="\"", new="&quot;")
  for attr in node.attributes {
    if attr.name.namespace_uri == Some(xml_ns) && attr.name.local_name == "base" {
      // An absolute base may use numeric entities or a particular quote
      // style. Do not re-escape an attribute whose value already matches.
      if attr.value == base {
        return None
      }
      return Some({
        start: attr.value_span.start.offset,
        end: attr.value_span.end.offset,
        value: escaped,
      })
    }
  }
  let pos = offset + 1 + node.name.qualified_name.length()
  Some({ start: pos, end: pos, value: " xml:base=\"\{escaped}\"", })
}

///|
/// Preserve comments and processing instructions between text/CDATA spans.
fn replace_text(
  edits : Array[Edit],
  segments : Array[(Int32, Int32)],
  target : String,
) -> Unit raise XspfError {
  guard !segments.is_empty() else { raise VerificationFailed }
  for i, segment in segments {
    let value = if i == 0 { escape_xml(target) } else { "" }
    edits.push({ start: segment.0, end: segment.1, value, })
  }
}

///|
/// Reparse absolute exports at an unrelated location and relative exports at
/// the specified destination. Verify referenced metadata in relative mode.
fn apply_edits(
  source : String,
  edits : Array[Edit],
  expected : Playlist,
  details? : Details,
) -> String raise XspfError {
  let out = StringBuilder()
  let mut cursor = 0
  for edit in edits {
    guard cursor <= edit.start &&
      edit.start <= edit.end &&
      edit.end <= source.length() else {
      raise VerificationFailed
    }
    out.write_stringview(source[cursor:edit.start])
    out.write_string(edit.value)
    cursor = edit.end
  }
  out.write_stringview(source[cursor:])
  let output = out.to_string()
  let actual = details.map(_ => Details::new())
  let destination = if details is Some(_) {
    expected.base
  } else {
    "file:///relocated/playlist.xspf"
  }
  let after = scan(output, destination, details?=actual) catch {
    _ => raise VerificationFailed
  }
  guard expected == after && details == actual else { raise VerificationFailed }
  output
}

///|
/// Pin the root base, leaving even relative media references as written.
pub fn pin(source : String, document_uri : String) -> String raise XspfError {
  let edits = []
  let parsed = scan(source, document_uri, edits~)
  apply_edits(source, edits, parsed)
}

///|
/// Mutate only the freshly parsed expectation. The caller's plan is never
/// used as a source of target URIs, even when verifying a separate file.
fn apply_moves(
  parsed : Playlist,
  rules : Rules,
  expected? : ArrayView[Move],
  reject_collisions~ : Bool = false,
) -> Unit raise XspfError {
  let moves = collect_moves(parsed, rules)
  if expected is Some(reviewed) && reviewed != moves[:] {
    raise PlanMismatch
  }
  guard !moves.is_empty() else { raise NoMatches }
  if reject_collisions && !find_collisions(parsed, moves).is_empty() {
    raise InvalidMapping(
      "destination collision between distinct locations. Run audit for details",
    )
  }
  for change in moves {
    parsed.tracks[change.track - 1].locations[change.mirror - 1] = change.destination
  }
}

///|
fn rewrite_locations(
  source : String,
  document_uri : String,
  rules? : Rules,
  expected? : ArrayView[Move],
  reject_collisions~ : Bool = false,
  layout? : Layout,
) -> String raise XspfError {
  let edits = []
  let media = []
  let details = layout.map(_ => Details::new())
  let parsed = scan(source, document_uri, edits~, media~, details?)
  if rules is Some(rules) {
    apply_moves(parsed, rules, expected?, reject_collisions~)
  }
  for item in media {
    let locations = parsed.tracks[item.track].locations
    let target = if layout is Some(dest) {
      let (text, resolved) = relative_location(dest, locations[item.mirror])
      locations[item.mirror] = resolved
      text
    } else {
      locations[item.mirror]
    }
    if target == item.text {
      continue
    }
    replace_text(edits, item.segments, target)
  }
  if layout is Some(dest) {
    // Attribute removals and metadata edits are collected during scanning.
    // Merge those edits with the locations decided after reviewing the plan.
    edits.sort_by((a, b) => a.start.compare(b.start))
    let expected = Playlist::{ ..parsed, base: dest.document.encode(), }
    return apply_edits(source, edits, expected, details?)
  }
  apply_edits(source, edits, parsed)
}

///|
/// Materialize each playback location for clients that ignore xml:base.
pub fn absolute(
  source : String,
  document_uri : String,
) -> String raise XspfError {
  rewrite_locations(source, document_uri)
}

///|
/// Emit portable absolute locations and move matches to a different library.
/// Supply a previously reviewed preview to reject changes to the move list.
/// Set reject_collisions to refuse merges of distinct locations.
pub fn relocate(
  source : String,
  document_uri : String,
  old_dir : String,
  new_dir : String,
  expected? : ArrayView[Move],
  reject_collisions~ : Bool = false,
) -> String raise XspfError {
  relocate_many(
    source,
    document_uri,
    [(old_dir, new_dir)],
    expected?,
    reject_collisions~,
  )
}

///|
/// Relocate several directory pairs in one pass. Each original candidate
/// matches at most one pair, using the longest source directory prefix.
/// Raises PlanMismatch for a stale preview and NoMatches for an empty move list.
/// With reject_collisions, newly merged locations raise InvalidMapping.
pub fn relocate_many(
  source : String,
  document_uri : String,
  mappings : ArrayView[(String, String)],
  expected? : ArrayView[Move],
  reject_collisions~ : Bool = false,
) -> String raise XspfError {
  rewrite_locations(
    source,
    document_uri,
    rules=directory_rules(mappings),
    expected?,
    reject_collisions~,
  )
}
