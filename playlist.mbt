///|
let xspf_ns = "http://xspf.org/ns/0/"

///|
let xml_ns = "http://www.w3.org/XML/1998/namespace"

///|
#derive(ToJson)
pub struct Track {
  mut title : String?
  mut creator : String?
  mut duration_ms : Int64?
  locations : Array[String]
  identifiers : Array[String]
}

///|
#derive(ToJson)
pub struct Playlist {
  version : String
  title : String?
  base : String
  tracks : Array[Track]
}

///|
priv struct Frame {
  kind : String
  base : @moonurl.Url
  data : StringBuilder
}

///|
fn resolve(base : @moonurl.Url, reference : String) -> @moonurl.Url raise {
  base.resolve(@moonurl.Url::decode(reference))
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
    ("trackList", "track") => "track"
    ("track", "title" | "creator" | "location" | "identifier" | "duration") =>
      element.name.local_name
    _ => "opaque"
  }
}

///|
fn finish_field(
  track : Track,
  field : String,
  text : String,
  base : @moonurl.Url,
) -> Unit raise {
  match field {
    "title" => {
      guard track.title is None else { fail("duplicate track title") }
      track.title = Some(text)
    }
    "creator" => {
      guard track.creator is None else { fail("duplicate track creator") }
      track.creator = Some(text)
    }
    "duration" => {
      guard track.duration_ms is None else { fail("duplicate duration") }
      let duration = @string.parse_int64(text)
      guard duration >= 0 else { fail("duration must not be negative") }
      track.duration_ms = Some(duration)
    }
    "location" | "identifier" => {
      guard !text.is_empty() else { fail("empty \{field}") }
      let uri = resolve(base, text).encode()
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
) -> Playlist raise {
  let base = @moonurl.Url::decode(document_uri)
  guard base.is_absolute() && base.fragment is None else {
    fail("use an absolute document URI without a fragment")
  }
  let reader = @xml.NamespaceReader::from_string(source)
  let stack : Array[Frame] = []
  let tracks : Array[Track] = []
  let mut version = ""
  let mut title = None
  let mut root_base = ""
  let mut seen_list = false
  while true {
    let event = reader.read_event()
    match event.kind {
      Eof => break
      DocType(_) =>
        fail("XSPF input must not contain a document type declaration")
      Text(s) | CData(s) => {
        if !stack.is_empty() {
          let frame = stack[stack.length() - 1]
          if frame.kind != "opaque" {
            frame.data.write_string(s)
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
              fail("expected an XSPF playlist root")
            }
            version = attribute(node, None, "version").unwrap_or("")
            guard version == "0" || version == "1" else {
              fail("missing or unsupported XSPF version")
            }
            "playlist"
          }
          Some(frame) => child_of(frame.kind, node)
        }
        let inherited = match parent {
          None => base
          Some(frame) => frame.base
        }
        let here = match attribute(node, Some(xml_ns), "base") {
          Some(value) if kind != "opaque" => resolve(inherited, value)
          _ => inherited
        }
        match kind {
          "playlist" => root_base = here.encode()
          "trackList" => {
            guard !seen_list else { fail("duplicate trackList") }
            seen_list = true
          }
          "track" =>
            tracks.push({
              title: None,
              creator: None,
              duration_ms: None,
              locations: [],
              identifiers: [],
            })
          _ => ()
        }
        stack.push({ kind, base: here, data: StringBuilder(), })
        if event.kind is Start(_) {
          continue
        }
      }
      End(_) => ()
      _ => continue
    }
    guard stack.pop() is Some(frame) else { fail("unexpected end of element") }
    let value = frame.data.to_string().trim().to_owned()
    match frame.kind {
      "playlistTitle" => {
        guard title is None else { fail("duplicate playlist title") }
        title = Some(value)
      }
      "location" | "creator" | "title" | "duration" | "identifier" =>
        finish_field(tracks[tracks.length() - 1], frame.kind, value, frame.base)
      _ => ()
    }
  }
  guard stack.is_empty() && seen_list else {
    fail("expected a complete playlist with a trackList")
  }
  { version, title, base: root_base, tracks, }
}
