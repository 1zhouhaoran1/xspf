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
priv enum ElementKind {
  Container(String)
  PlaylistField(String)
  TrackField(String)
  Reference(String)
  TextField(String)
  Extension
  Opaque
}

///|
/// Optional fields used when exporting relative paths or comparing files.
/// Track zero denotes playlist metadata. Keep extension slices opaque.
#derive(Eq)
priv struct Details {
  fields : Map[(Int32, String), Array[String]]
  extensions : Map[Int32, Array[StringView]]
}

///|
fn Details::new() -> Details {
  { fields: Map([]), extensions: Map([]), }
}

///|
fn Details::record(
  self : Details,
  track : Int32,
  field : String,
  value : String,
) -> Unit {
  self.fields.get_or_init((track, field), () => []).push(value)
}

///|
priv struct Frame {
  kind : ElementKind
  start : @xml.SourcePosition
  base : @moonurl.Url
  segments : Array[(Int32, Int32)]?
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
fn child_of(
  parent : ElementKind,
  element : @xml.NamespaceElement,
  pos : @xml.SourcePosition,
  read_details : Bool,
) -> ElementKind raise XspfError {
  let container = match parent {
    Opaque | Extension => return Opaque
    PlaylistField(key) | TrackField(key) | Reference(key) | TextField(key) =>
      raise invalid(pos, "nested elements are not allowed in \{key}")
    Container(name) => name
  }
  if element.name.namespace_uri != Some(xspf_ns) {
    return Opaque
  }
  let name = element.name.local_name
  // Use the same field selection for relative exports and file comparison.
  // A child's local name never overrides an opaque parent.
  if read_details {
    match (container, name) {
      ("playlist", "attribution") => return Container(name)
      ("playlist" | "track", "extension") => return Extension
      ("playlist" | "track", "annotation" | "meta") | ("playlist", "date") =>
        return TextField(name)
      ("attribution", "location" | "identifier") =>
        return Reference("attribution." + name)
      ("playlist" | "track", "info" | "image" | "link")
      | ("playlist", "license" | "location" | "identifier") =>
        return Reference(name)
      _ => ()
    }
  }
  match (container, name) {
    ("playlist", "trackList") | ("trackList", "track") => Container(name)
    ("playlist", "title" | "creator") => PlaylistField(name)
    ("trackList", _) | (_, "playlist" | "trackList" | "track") =>
      raise invalid(pos, "unexpected \{name} inside \{container}")
    (
      "track",
      "title"
      | "creator"
      | "album"
      | "trackNum"
      | "location"
      | "identifier"
      | "duration",
    ) => TrackField(name)
    _ => Opaque
  }
}

///|
fn finish_field(
  track : Track,
  number : Int32,
  frame : Frame,
  field : String,
  text : String,
) -> Unit raise XspfError {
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
  edits? : Array[Edit],
  media? : Array[MediaSpan],
  details? : Details,
) -> Playlist raise XspfError {
  let base = document_base(document_uri)
  let read_details = details is Some(_)
  let reader = @xml.NamespaceReader::from_string(source)
  let stack : Array[Frame] = []
  // Recognized fields cannot nest. Share one text buffer across the leaves,
  // and never accumulate text from a player-specific extension.
  let data = StringBuilder()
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
          if frame.segments is Some(segments) {
            segments.push((pos.offset, event.span.end.offset))
          }
          match frame.kind {
            PlaylistField(_) | TrackField(_) | Reference(_) | TextField(_) =>
              data.write_string(s)
            Container(name) if !s.trim().is_empty() =>
              raise invalid(pos, "unexpected text inside \{name}")
            _ => ()
          }
        }
        continue
      }
      Start(node) | Empty(node) => {
        let parent = stack.last()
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
            Container("playlist")
          }
          Some(frame) => child_of(frame.kind, node, pos, read_details)
        }
        let inherited = match parent {
          None => base
          Some(frame) => frame.base
        }
        let here = match attribute(node, Some(xml_ns), "base") {
          Some(value) if !(kind is (Opaque | Extension)) =>
            resolve(inherited, value, pos, "xml:base")
          _ => inherited
        }
        if details is Some(values) &&
          kind is (Reference("link") | TextField("meta")) {
          let owner = if parent is Some({ kind: Container("track"), .. }) {
            tracks.length()
          } else {
            0
          }
          values.record(
            owner,
            node.name.local_name + ".rel",
            attribute(node, None, "rel").unwrap_or(""),
          )
        }
        if read_details &&
          edits is Some(changes) &&
          kind
          is (Container("playlist" | "trackList" | "track")
          | TrackField("location")) {
          remove_base(source, node, changes)
        }
        match kind {
          Container("playlist") => {
            root_base = here.encode()
            if !read_details &&
              edits is Some(edits) &&
              root_edit(node, pos.offset, root_base) is Some(edit) {
              edits.push(edit)
            }
          }
          Container("trackList") => {
            guard !seen_list else { raise invalid(pos, "duplicate trackList") }
            seen_list = true
          }
          Container("track") =>
            tracks.push({
              title: None,
              creator: None,
              album: None,
              track_num: None,
              duration_ms: None,
              locations: [],
              identifiers: [],
            })
          PlaylistField(_) | TrackField(_) | Reference(_) | TextField(_) =>
            data.reset(keep_capacity=true)
          _ => ()
        }
        stack.push({
          kind,
          start: pos,
          base: here,
          segments: if (kind is TrackField("location") && media is Some(_)) ||
            (
              read_details &&
              edits is Some(_) &&
              kind is (Reference(_) | TrackField("identifier"))
            ) {
            Some([])
          } else {
            None
          },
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
    let owner = if read_details &&
      stack.last() is Some({ kind: Container("track"), .. }) {
      tracks.length()
    } else {
      0
    }
    match frame.kind {
      Container("trackList") if version == "0" && tracks.is_empty() =>
        raise invalid(frame.start, "XSPF 0 requires at least one track")
      PlaylistField("title") => {
        guard title is None else {
          raise invalid(frame.start, "duplicate playlist title")
        }
        title = Some(data.to_string().trim().to_owned())
      }
      PlaylistField("creator") => {
        guard creator is None else {
          raise invalid(frame.start, "duplicate playlist creator")
        }
        creator = Some(data.to_string().trim().to_owned())
      }
      Extension =>
        if details is Some(values) {
          values.extensions
          .get_or_init(owner, () => [])
          .push(source[frame.start.offset:event.span.end.offset])
        }
      TextField(field) =>
        if details is Some(values) {
          values.record(owner, field, data.to_string().trim().to_owned())
        }
      Reference(field) => {
        let value = data.to_string().trim().to_owned()
        let target = if value.is_empty() {
          ""
        } else {
          resolve(frame.base, value, frame.start, field).encode()
        }
        if details is Some(values) {
          if field.has_prefix("attribution.") {
            // Attribution mixes identifiers and locations in a single ordered list.
            values.record(owner, "attribution.order", field)
          }
          values.record(owner, field, target)
        }
        if target != value &&
          frame.segments is Some(parts) &&
          edits is Some(changes) {
          replace_text(changes, parts, target)
        }
      }
      TrackField(field) => {
        let value = data.to_string().trim().to_owned()
        let track = tracks[tracks.length() - 1]
        finish_field(track, tracks.length(), frame, field, value)
        if field == "identifier" &&
          frame.segments is Some(parts) &&
          edits is Some(changes) {
          let target = track.identifiers[track.identifiers.length() - 1]
          if target != value {
            replace_text(changes, parts, target)
          }
        } else if frame.segments is Some(segments) && media is Some(media) {
          media.push({
            track: tracks.length() - 1,
            mirror: track.locations.length() - 1,
            text: value,
            segments,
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
