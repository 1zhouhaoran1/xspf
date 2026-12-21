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
  prefix : String
  destination : String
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
) -> Array[Rule] raise XspfError {
  guard !mappings.is_empty() else {
    raise InvalidMapping("expected at least one pair of directory URIs")
  }
  let rules = []
  let seen : Map[String, Int32] = Map([])
  for i, pair in mappings {
    let prefix = match_key(directory(pair.0))
    let target = directory(pair.1)
    guard prefix != match_key(target) else {
      raise InvalidMapping("mapping \{i + 1} needs two distinct directories")
    }
    if seen.get(prefix) is Some(previous) {
      raise InvalidMapping(
        "mappings \{previous} and \{i + 1} share a source directory",
      )
    }
    seen[prefix] = i + 1
    rules.push(Rule::{ prefix, destination: target.encode(), })
  }
  rules.sort_by((a, b) => b.prefix.length().compare(a.prefix.length()))
  rules
}

///|
fn collect_moves(
  parsed : Playlist,
  rules : Array[Rule],
) -> Array[Move] raise XspfError {
  let moves = []
  for i, track in parsed.tracks {
    for j, original in track.locations {
      let uri = @moonurl.Url::decode(original) catch {
        _ => raise VerificationFailed
      }
      let key = match_key(uri)
      for rule in rules {
        if key.strip_prefix(rule.prefix) is Some(rest) {
          moves.push(Move::{
            track: i + 1,
            mirror: j + 1,
            original,
            destination: rule.destination + rest.to_owned(),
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
