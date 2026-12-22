///|
/// A difference at a playlist field or a one-based track position. Index
/// identifies a repeated field (e.g. candidate, identifier or extension).
/// Kind is "added", "removed" or "changed". Numeric values use decimal text.
/// Extension contents are never included in the report.
#derive(Eq, ToJson)
pub struct Difference {
  field : String
  track : Int32?
  index : Int32?
  kind : String
  expected : String?
  actual : String?
}

///|
/// The expected side is the source after applying any directory mappings.
/// Differences are positional; tracks are never reordered to find a match.
#derive(Eq, ToJson)
pub struct VerificationReport {
  matches : Bool
  expected_tracks : Int32
  actual_tracks : Int32
  expected_locations : Int32
  actual_locations : Int32
  differences : Array[Difference]
}

///|
fn compare_value(
  changes : Array[Difference],
  field : String,
  left : String?,
  right : String?,
  track? : Int32,
  index? : Int32,
) -> Unit {
  if left == right {
    return
  }
  let kind = match (left, right) {
    (None, _) => "added"
    (_, None) => "removed"
    _ => "changed"
  }
  changes.push({ field, track, index, kind, expected: left, actual: right, })
}

///|
fn compare_list(
  changes : Array[Difference],
  field : String,
  left : Array[String],
  right : Array[String],
  track? : Int32,
) -> Unit raise XspfError {
  let uri = field
    is ("location"
    | "identifier"
    | "info"
    | "image"
    | "license"
    | "link"
    | "attribution.location"
    | "attribution.identifier")
  for i = 0; i < left.length().max(right.length()); i = i + 1 {
    let a = left.get(i)
    let b = right.get(i)
    if uri &&
      a is Some(first) &&
      b is Some(second) &&
      first != second &&
      location_key(first) == location_key(second) {
      continue
    }
    compare_value(changes, field, a, b, track?, index=i + 1)
  }
}

///|
fn compare_track(
  changes : Array[Difference],
  track : Int32,
  a : Track,
  b : Track,
) -> Unit raise XspfError {
  compare_value(changes, "title", a.title, b.title, track~)
  compare_value(changes, "creator", a.creator, b.creator, track~)
  compare_value(changes, "album", a.album, b.album, track~)
  compare_value(
    changes,
    "track_num",
    a.track_num.map(n => n.to_string()),
    b.track_num.map(n => n.to_string()),
    track~,
  )
  compare_value(
    changes,
    "duration_ms",
    a.duration_ms.map(n => n.to_string()),
    b.duration_ms.map(n => n.to_string()),
    track~,
  )
  compare_list(changes, "location", a.locations, b.locations, track~)
  compare_list(changes, "identifier", a.identifiers, b.identifiers, track~)
}

///|
fn owner_number(owner : Int32) -> Int32? {
  if owner == 0 {
    None
  } else {
    Some(owner)
  }
}

///|
fn compare_details(
  changes : Array[Difference],
  a : Details,
  b : Details,
) -> Unit raise XspfError {
  for key, items in a.fields {
    compare_list(
      changes,
      key.1,
      items,
      b.fields.get_or_default(key, []),
      track?=owner_number(key.0),
    )
  }
  for key, items in b.fields {
    if !a.fields.contains(key) {
      compare_list(changes, key.1, [], items, track?=owner_number(key.0))
    }
  }
  // Compare the original XML spans, not parsed or reserialized subtrees.
  // Only name the position in the report; a player payload can be large.
  let owners = a.extensions.keys().to_array()
  for key in b.extensions.keys() {
    if !a.extensions.contains(key) {
      owners.push(key)
    }
  }
  for owner in owners {
    let left = a.extensions.get_or_default(owner, [])
    let right = b.extensions.get_or_default(owner, [])
    for i = 0; i < left.length().max(right.length()); i = i + 1 {
      let kind = match (left.get(i), right.get(i)) {
        (None, _) => "added"
        (_, None) => "removed"
        (Some(x), Some(y)) => if x == y { continue } else { "changed" }
      }
      changes.push({
        field: "extension",
        track: owner_number(owner),
        index: Some(i + 1),
        kind,
        expected: None,
        actual: None,
      })
    }
  }
}

///|
fn location_count(playlist : Playlist) -> Int32 {
  let mut total = 0
  for track in playlist.tracks {
    total += track.locations.length()
  }
  total
}

///|
/// Reopen two playlists at their own document URIs. Compare XSPF metadata,
/// ordered candidates and identifiers, plus each XSPF extension's raw XML.
/// The spelling of xml:base, relative paths, and formatting outside extensions
/// need not agree. This function performs no network or filesystem access.
/// Mismatches are data; invalid input, invalid mappings and stale plans raise.
pub fn verify_export(
  source : String,
  document_uri : String,
  exported : String,
  exported_uri : String,
  mappings~ : ArrayView[(String, String)] = [],
  expected? : ArrayView[Move],
) -> VerificationReport raise XspfError {
  let original_details = Details::new()
  let a = scan(source, document_uri, details=original_details)
  if !mappings.is_empty() {
    apply_moves(a, directory_rules(mappings), expected?)
  } else if expected is Some(_) {
    raise InvalidMapping("review requires directory mappings")
  }
  let result_details = Details::new()
  let b = scan(exported, exported_uri, details=result_details) catch {
    InvalidPlaylist(line~, column~, reason~) =>
      raise InvalidPlaylist(
        line~,
        column~,
        reason="exported playlist: " + reason,
      )
    InvalidUri(reason) => raise InvalidUri("exported playlist: " + reason)
    e => raise e
  }
  let changes = []
  compare_value(changes, "version", Some(a.version), Some(b.version))
  compare_value(changes, "title", a.title, b.title)
  compare_value(changes, "creator", a.creator, b.creator)
  let left = a.tracks.length()
  let right = b.tracks.length()
  compare_value(
    changes,
    "tracks",
    Some(left.to_string()),
    Some(right.to_string()),
  )
  for i = 0; i < left.min(right); i = i + 1 {
    compare_track(changes, i + 1, a.tracks[i], b.tracks[i])
  }
  compare_details(changes, original_details, result_details)
  {
    matches: changes.is_empty(),
    expected_tracks: left,
    actual_tracks: right,
    expected_locations: location_count(a),
    actual_locations: location_count(b),
    differences: changes,
  }
}
