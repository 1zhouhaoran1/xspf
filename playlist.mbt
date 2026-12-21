///|
let xspf_ns = "http://xspf.org/ns/0/"

///|
let xml_ns = "http://www.w3.org/XML/1998/namespace"

///|
/// Each track retains its playback candidates and identifiers in source order.
#derive(ToJson, Eq)
pub struct Track {
  mut title : String?
  mut creator : String?
  mut album : String?
  mut track_num : Int32?
  mut duration_ms : Int64?
  locations : Array[String]
  identifiers : Array[String]
}

///|
/// The effective root base and the tracks in playback order.
#derive(ToJson, Eq)
pub struct Playlist {
  version : String
  title : String?
  creator : String?
  base : String
  tracks : Array[Track]
}

///|
priv struct Frame {
  kind : String
  start : @xml.SourcePosition
  base : @moonurl.Url
  data : StringBuilder
  segments : Array[(Int32, Int32)]
}

///|
fn attribute(
  node : @xml.NamespaceElement,
  ns : String?,
  key : String,
) -> String? {
  for attr in node.attributes {
    if attr.name.local_name == key && attr.name.namespace_uri == ns {
      return Some(attr.value)
    }
  }
  None
}

///|
fn child_of(parent : String, element : @xml.NamespaceElement) -> String {
  if element.name.namespace_uri != Some(xspf_ns) {
    return "opaque"
  }
  match (parent, element.name.local_name) {
    ("playlist", "trackList") => "trackList"
    ("playlist", "title") => "playlistTitle"
    ("playlist", "creator") => "playlistCreator"
    ("trackList", "track") => "track"
    (
      "track",
      "title"
      | "creator"
      | "album"
      | "trackNum"
      | "location"
      | "identifier"
      | "duration",
    ) => element.name.local_name
    _ => "opaque"
  }
}

///|
fn finish_field(
  track : Track,
  number : Int32,
  frame : Frame,
  text : String,
) -> Unit raise XspfError {
  let field = frame.kind
  let label = "track \{number} \{field}"
  let duplicate = fn() { invalid(frame.start, "duplicate \{label}") }
  match field {
    "title" => {
      guard track.title is None else { raise duplicate() }
      track.title = Some(text)
    }
    "creator" => {
      guard track.creator is None else { raise duplicate() }
      track.creator = Some(text)
    }
    "album" => {
      guard track.album is None else { raise duplicate() }
      track.album = Some(text)
    }
    "trackNum" => {
      guard track.track_num is None else { raise duplicate() }
      let error = invalid(
        frame.start,
        "\{label} must be a positive decimal Int",
      )
      guard !text.contains_char('_') else { raise error }
      let n = @string.parse_int(text, radix=10) catch { _ => raise error }
      guard n > 0 else { raise error }
      track.track_num = Some(n)
    }
    "duration" => {
      guard track.duration_ms is None else { raise duplicate() }
      // The integer parser also accepts MoonBit literals such as 0x10 and 1_000.
      let error = invalid(
        frame.start,
        "\{label} must be nonnegative decimal Int64 milliseconds",
      )
      guard !text.contains_char('_') else { raise error }
      let duration = @string.parse_int64(text, radix=10) catch {
        _ => raise error
      }
      guard duration >= 0 else { raise error }
      track.duration_ms = Some(duration)
    }
    "location" | "identifier" => {
      let ordinal = if field == "location" {
        track.locations.length() + 1
      } else {
        track.identifiers.length() + 1
      }
      let context = "\{label} \{ordinal}"
      guard !text.is_empty() else {
        raise invalid(frame.start, "empty \{context}")
      }
      let uri = resolve(frame.base, text, frame.start, context).encode()
      if field == "location" {
        track.locations.push(uri)
      } else {
        track.identifiers.push(uri)
      }
    }
    _ => ()
  }
}

///|
/// The document URI denotes the original playlist file, including its filename.
pub fn inspect_playlist(
  source : String,
  document_uri : String,
) -> Playlist raise XspfError {
  scan(source, document_uri)
}

///|
fn scan(
  source : String,
  document_uri : String,
  capture? : Capture,
) -> Playlist raise XspfError {
  let base = document_base(document_uri)
  let reader = @xml.NamespaceReader::from_string(source)
  let stack : Array[Frame] = []
  let tracks : Array[Track] = []
  let mut version = ""
  let mut title = None
  let mut creator = None
  let mut root_base = ""
  let mut seen_list = false
  while true {
    let event = reader.read_event() catch {
      At(error~, span~) => raise invalid(span.start, error.to_string())
    }
    let pos = event.span.start
    match event.kind {
      Eof => break
      Decl(encoding=Some(encoding), ..) => {
        guard encoding.to_lower() is ("utf-8" | "utf8") else {
          raise invalid(pos, "expected a UTF-8 XML declaration")
        }
        continue
      }
      DocType(_) =>
        raise invalid(
          pos, "XSPF input must not contain a document type declaration",
        )
      Text(s) | CData(s) => {
        if !stack.is_empty() {
          let frame = stack[stack.length() - 1]
          if frame.kind == "location" && capture is Some(_) {
            frame.segments.push(
              (event.span.start.offset, event.span.end.offset),
            )
          }
          match frame.kind {
            "playlistTitle"
            | "playlistCreator"
            | "title"
            | "album"
            | "trackNum"
            | "location"
            | "duration"
            | "identifier"
            | "creator" => frame.data.write_string(s)
            "playlist" | "trackList" | "track" if !s.trim().is_empty() =>
              raise invalid(pos, "unexpected text inside \{frame.kind}")
            _ => ()
          }
        }
        continue
      }
      Start(node) | Empty(node) => {
        let parent = if stack.is_empty() {
          None
        } else {
          Some(stack[stack.length() - 1])
        }
        let kind = match parent {
          None => {
            guard version == "" &&
              node.name.namespace_uri == Some(xspf_ns) &&
              node.name.local_name == "playlist" else {
              raise invalid(pos, "expected an XSPF playlist root")
            }
            version = attribute(node, None, "version").unwrap_or("")
            guard version == "0" || version == "1" else {
              raise invalid(pos, "missing or unsupported XSPF version")
            }
            "playlist"
          }
          Some(frame) => {
            guard ["playlist", "trackList", "track", "opaque"].contains(
              frame.kind,
            ) else {
              raise invalid(
                pos,
                "nested elements are not allowed in \{frame.kind}",
              )
            }
            child_of(frame.kind, node)
          }
        }
        let inherited = match parent {
          None => base
          Some(frame) => frame.base
        }
        let here = match attribute(node, Some(xml_ns), "base") {
          Some(value) if kind != "opaque" =>
            resolve(inherited, value, pos, "xml:base")
          _ => inherited
        }
        match kind {
          "playlist" => {
            root_base = here.encode()
            if capture is Some(plan) {
              plan.edits.push(
                root_edit(node, event.span.start.offset, root_base),
              )
            }
          }
          "trackList" => {
            guard !seen_list else { raise invalid(pos, "duplicate trackList") }
            seen_list = true
          }
          "track" =>
            tracks.push({
              title: None,
              creator: None,
              album: None,
              track_num: None,
              duration_ms: None,
              locations: [],
              identifiers: [],
            })
          _ => ()
        }
        stack.push({
          kind,
          start: pos,
          base: here,
          data: StringBuilder(),
          segments: [],
        })
        if event.kind is Start(_) {
          continue
        }
      }
      End(_) => ()
      _ => continue
    }
    guard stack.pop() is Some(frame) else {
      raise invalid(pos, "unexpected end of element")
    }
    let value = frame.data.to_string().trim().to_owned()
    match frame.kind {
      "playlistTitle" => {
        guard title is None else {
          raise invalid(frame.start, "duplicate playlist title")
        }
        title = Some(value)
      }
      "playlistCreator" => {
        guard creator is None else {
          raise invalid(frame.start, "duplicate playlist creator")
        }
        creator = Some(value)
      }
      "location"
      | "creator"
      | "title"
      | "duration"
      | "identifier"
      | "album"
      | "trackNum" => {
        let track = tracks[tracks.length() - 1]
        finish_field(track, tracks.length(), frame, value)
        if frame.kind == "location" && capture is Some(plan) {
          plan.media.push({
            track: tracks.length() - 1,
            mirror: track.locations.length() - 1,
            text: value,
            segments: frame.segments,
          })
        }
      }
      _ => ()
    }
  }
  guard stack.is_empty() && seen_list else {
    raise InvalidPlaylist(
      line=reader.line(),
      column=reader.column(),
      reason="expected a complete playlist with a trackList",
    )
  }
  { version, title, creator, base: root_base, tracks, }
}
