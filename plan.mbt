///|
/// An individual candidate address change. Track and mirror are one-based
/// positions in the original playlist, including tracks without locations.
#derive(ToJson, FromJson, Eq)
pub struct Move {
  track : Int32
  mirror : Int32
  original : String
  destination : String
}

///|
priv struct Rule {
  index : Int32
  destination : String
}

///|
priv struct Rules {
  by_prefix : Map[String, Rule]
  lengths : Array[Int32]
}

///|
/// Compare schemes and hosts case-insensitively. RFC 8089 permits both
/// file:/path and file:///path. Keep the original spelling for output.
fn match_key(uri : @moonurl.Url) -> String {
  let key = @moonurl.Url::{
    ..uri,
    scheme: uri.scheme.map(s => s.to_lower()),
    host: if local_file_path(uri) {
      Some("")
    } else {
      uri.host.map(s => s.to_lower())
    },
  }
  key.encode()
}

///|
fn directory_rules(
  mappings : ArrayView[(String, String)],
) -> Rules raise XspfError {
  guard !mappings.is_empty() else {
    raise InvalidMapping("expected at least one pair of directory URIs")
  }
  let by_prefix : Map[String, Rule] = Map([])
  let lengths : Map[Int32, Unit] = Map([])
  for i, pair in mappings {
    let prefix = match_key(directory(pair.0))
    let target = directory(pair.1)
    guard prefix != match_key(target) else {
      raise InvalidMapping("mapping \{i + 1} needs two distinct directories")
    }
    if by_prefix.get(prefix) is Some(previous) {
      raise InvalidMapping(
        "mappings \{previous.index + 1} and \{i + 1} share a source directory",
      )
    }
    by_prefix[prefix] = { index: i, destination: target.encode(), }
    lengths[prefix.length()] = ()
  }
  // Many unrelated folders can have the same length. Only probe actual
  // directory boundaries, longest first, without scanning every rule.
  let sizes = lengths.keys().to_array()
  sizes.sort_by((a, b) => b.compare(a))
  { by_prefix, lengths: sizes, }
}

///|
fn location_key(text : String) -> String raise XspfError {
  let uri = @moonurl.Url::decode(text) catch { _ => raise VerificationFailed }
  match_key(uri)
}

///|
fn collect_moves(
  parsed : Playlist,
  rules : Rules,
  counts? : Array[Int32],
) -> Array[Move] raise XspfError {
  let moves = []
  for i, track in parsed.tracks {
    for j, original in track.locations {
      let key = location_key(original)
      for size in rules.lengths {
        if size <= key.length() &&
          key[size - 1].to_int() == 0x2F &&
          rules.by_prefix.get(key[:size].to_owned()) is Some(rule) {
          if counts is Some(totals) {
            totals[rule.index] += 1
          }
          moves.push(Move::{
            track: i + 1,
            mirror: j + 1,
            original,
            destination: rule.destination + key[size:].to_owned(),
          })
          break
        }
      }
    }
  }
  moves
}

///|
/// Preview changes in track and candidate order. An empty result is valid.
pub fn plan_moves(
  source : String,
  document_uri : String,
  old_dir : String,
  new_dir : String,
) -> Array[Move] raise XspfError {
  plan_moves_many(source, document_uri, [(old_dir, new_dir)])
}

///|
/// Preview a list of (source, destination) URI directory pairs together.
/// Nested sources take precedence over their parents, independent of order.
/// Duplicate source directories are ambiguous and rejected.
pub fn plan_moves_many(
  source : String,
  document_uri : String,
  mappings : ArrayView[(String, String)],
) -> Array[Move] raise XspfError {
  let rules = directory_rules(mappings)
  collect_moves(inspect_playlist(source, document_uri), rules)
}
