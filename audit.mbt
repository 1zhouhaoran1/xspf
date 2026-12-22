///|
/// A track without playback locations may still have useful identifiers.
/// Track numbers and candidate numbers in all reports are one-based.
#derive(Eq, ToJson)
pub struct UnlocatedTrack {
  track : Int32
  identifiers : Int32
}

///|
/// A repeated candidate within one track, before any mappings are applied.
#derive(Eq, ToJson)
pub struct DuplicateLocation {
  track : Int32
  first_mirror : Int32
  mirror : Int32
  location : String
}

///|
/// The number of locations won by this rule after resolving nested sources.
#derive(Eq, ToJson)
pub struct MappingUsage {
  source : String
  destination : String
  matches : Int32
}

///|
/// A candidate in the input, including an unmoved candidate at a new target.
#derive(Eq, ToJson)
pub struct Candidate {
  track : Int32
  mirror : Int32
  original : String
}

///|
/// Multiple distinct input URIs would converge on a single destination.
/// Entries are in document order, including repeated uses of the same URI.
#derive(Eq, ToJson)
pub struct Collision {
  destination : String
  candidates : Array[Candidate]
}

///|
/// An offline audit of the source and the effects of the supplied mappings.
/// This does not test media availability or compare files on disk.
#derive(Eq, ToJson)
pub struct AuditReport {
  tracks : Int32
  locations : Int32
  tracks_with_mirrors : Int32
  moved_tracks : Int32
  moved_locations : Int32
  without_locations : Array[UnlocatedTrack]
  duplicates : Array[DuplicateLocation]
  mappings : Array[MappingUsage]
  collisions : Array[Collision]
}

///|
priv struct Target {
  mut first_source : String?
  group : Collision
  mut merged : Bool
}

///|
/// Read moves in document order alongside the original locations. Looking at
/// the moves alone would miss an unchanged location already at a destination.
fn find_collisions(
  parsed : Playlist,
  moves : Array[Move],
  duplicates? : Array[DuplicateLocation],
) -> Array[Collision] raise XspfError {
  let groups : Map[String, Target] = Map([])
  // A newly introduced conflict always includes at least one move. Index
  // only those destinations, even for very large mostly unchanged playlists.
  let targets = []
  for change in moves {
    let key = location_key(change.destination)
    let entry = groups.get_or_init(key, () => {
      first_source: None,
      group: { destination: change.destination, candidates: [], },
      merged: false,
    })
    targets.push(entry)
  }
  let ordered = []
  let mut next = 0
  for i, track in parsed.tracks {
    if moves.is_empty() && track.locations.length() < 2 {
      continue
    }
    let seen : Map[String, Int32]? = if duplicates is Some(_) &&
      track.locations.length() > 1 {
      Some(Map([]))
    } else {
      None
    }
    for j, original in track.locations {
      let key = location_key(original)
      if duplicates is Some(repeated) && seen is Some(seen) {
        if seen.get(key) is Some(first) {
          repeated.push({
            track: i + 1,
            first_mirror: first,
            mirror: j + 1,
            location: original,
          })
        } else {
          seen[key] = j + 1
        }
      }
      let entry = if next < moves.length() &&
        moves[next].track == i + 1 &&
        moves[next].mirror == j + 1 {
        let item = targets[next]
        next += 1
        item
      } else {
        guard groups.get(key) is Some(item) else { continue }
        item
      }
      match entry.first_source {
        None => {
          ordered.push(entry)
          entry.first_source = Some(key)
        }
        Some(first) if key != first => entry.merged = true
        _ => ()
      }
      entry.group.candidates.push({ track: i + 1, mirror: j + 1, original, })
    }
  }
  let collisions = []
  for entry in ordered {
    if entry.merged {
      collisions.push(entry.group)
    }
  }
  collisions
}

///|
/// Check missing and repeated candidates, optionally previewing directory
/// usage and newly merged destinations. Rules are reported in input order.
/// A rule that matches nothing is reported with zero matches.
pub fn audit_playlist(
  source : String,
  document_uri : String,
  mappings~ : ArrayView[(String, String)] = [],
) -> AuditReport raise XspfError {
  let parsed = inspect_playlist(source, document_uri)
  let counts = Array::make(mappings.length(), 0)
  let moves = if mappings.is_empty() {
    []
  } else {
    collect_moves(parsed, directory_rules(mappings), counts~)
  }
  let usage : Array[MappingUsage] = []
  for i, pair in mappings {
    usage.push({ source: pair.0, destination: pair.1, matches: counts[i], })
  }
  let mut locations = 0
  let mut tracks_with_mirrors = 0
  let without_locations : Array[UnlocatedTrack] = []
  for i, track in parsed.tracks {
    locations += track.locations.length()
    if track.locations.is_empty() {
      without_locations.push({
        track: i + 1,
        identifiers: track.identifiers.length(),
      })
    } else if track.locations.length() > 1 {
      tracks_with_mirrors += 1
    }
  }
  let mut moved_tracks = 0
  let mut previous = 0
  for change in moves {
    if change.track != previous {
      moved_tracks += 1
      previous = change.track
    }
  }
  let duplicates = []
  let collisions = find_collisions(parsed, moves, duplicates~)
  {
    tracks: parsed.tracks.length(),
    locations,
    tracks_with_mirrors,
    moved_tracks,
    moved_locations: moves.length(),
    without_locations,
    duplicates,
    mappings: usage,
    collisions,
  }
}
