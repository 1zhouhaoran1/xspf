///|
/// Destination-specific information shared by every playback candidate.
priv struct Layout {
  document : @moonurl.Url
  folders : Array[StringView]?
  root : String?
}

///|
/// An empty segment or an encoded dot segment can be interpreted differently
/// by file and URL clients. Preserve the absolute URI in those cases.
fn path_parts(uri : @moonurl.Url) -> Array[StringView]? {
  guard uri.path.has_prefix("/") && !uri.path.contains("//") else {
    return None
  }
  let parts = uri.path[1:].split("/").to_array()
  for part in parts {
    if part.contains_char('%') &&
      @moonurl.normalize_escapes(part) is ("." | "..") {
      return None
    }
  }
  Some(parts)
}

///|
fn relative_layout(
  destination : String,
  root : String?,
) -> Layout raise XspfError {
  let document = document_base(destination)
  let scope = match root {
    None => None
    Some(text) => {
      let prefix = match_key(directory(text))
      guard match_key(document).has_prefix(prefix) else {
        raise InvalidMapping(
          "destination playlist is outside the relative root",
        )
      }
      Some(prefix)
    }
  }
  let folders = path_parts(document)
  if folders is Some(parts) {
    // A document URI always has a non-empty filename.
    ignore(parts.pop())
  }
  { document, folders, root: scope, }
}

///|
fn drive(part : StringView) -> Bool {
  part is [letter, ':'] && letter.is_ascii_alphabetic()
}

///|
/// Only local volumes, UNC shares and same-origin HTTP(S) paths have a
/// predictable common hierarchy. Never generate ../../D:/ or change shares.
fn shared_hierarchy(
  document : @moonurl.Url,
  folders : Array[StringView],
  uri : @moonurl.Url,
  parts : Array[StringView],
) -> Bool {
  guard document.scheme is Some(scheme) &&
    uri.scheme is Some(other) &&
    scheme.to_lower() == other.to_lower() &&
    document.userinfo is None &&
    uri.userinfo is None &&
    document.port == uri.port else {
    return false
  }
  let host = document.host.unwrap_or("").to_lower()
  guard host == uri.host.unwrap_or("").to_lower() else { return false }
  match scheme.to_lower() {
    "http" | "https" => true
    "file" => {
      let first = folders.get(0).unwrap_or("")
      let second = parts.get(0).unwrap_or("")
      if !host.is_empty() || drive(first) || drive(second) {
        return !first.is_empty() && first == second && parts.length() > 1
      }
      true
    }
    _ => false
  }
}

///|
/// Return the written reference and its expected absolute spelling. Paths,
/// escapes, queries and fragments are never decoded or case folded.
fn relative_location(
  layout : Layout,
  target : String,
) -> (String, String) raise XspfError {
  let absolute = (target, target)
  let uri = @moonurl.Url::decode(target) catch { _ => raise VerificationFailed }
  if layout.root is Some(prefix) && !match_key(uri).has_prefix(prefix) {
    return absolute
  }
  guard layout.folders is Some(folders) &&
    path_parts(uri) is Some(parts) &&
    shared_hierarchy(layout.document, folders, uri, parts) else {
    return absolute
  }
  let mut common = 0
  // The last target segment names the resource, even if it is empty (a
  // directory) or happens to have the same spelling as a parent folder.
  while common < folders.length() &&
        common + 1 < parts.length() &&
        folders[common] == parts[common] {
    common += 1
  }
  let out = StringBuilder()
  for i = common; i < folders.length(); i = i + 1 {
    out.write_string("../")
  }
  // A colon in the first relative path segment would introduce a scheme.
  if common == folders.length() &&
    (parts[common].is_empty() || parts[common].contains_char(':')) {
    out.write_string("./")
  }
  for i = common; i < parts.length(); i = i + 1 {
    if i != common {
      out.write_char('/')
    }
    out.write_stringview(parts[i])
  }
  if uri.query is Some(query) {
    out.write_char('?')
    out.write_string(query)
  }
  if uri.fragment is Some(fragment) {
    out.write_char('#')
    out.write_string(fragment)
  }
  let resolved = @moonurl.Url::{
    ..uri,
    scheme: layout.document.scheme,
    host: layout.document.host,
  }
  (out.to_string(), resolved.encode())
}

///|
/// Drop inherited bases only on the path to playback locations. Reading the
/// XML attribute's own span avoids editing a lookalike in an extension.
fn remove_base(
  source : String,
  node : @xml.NamespaceElement,
  edits : Array[Edit],
) -> Unit {
  for attr in node.attributes {
    if attr.name.namespace_uri == Some(xml_ns) && attr.name.local_name == "base" {
      let start = attr.span.start.offset
      let left = if start > 0 && source[start - 1].to_int() == 0x20 {
        start - 1
      } else {
        start
      }
      edits.push({ start: left, end: attr.span.end.offset, value: "", })
      return
    }
  }
}

///|
/// Write locations relative to the new playlist file, optionally moving
/// selected directories first. A root restricts relative paths to a shared
/// subtree. Other locations retain absolute URIs. Mappings use the same
/// preview and collision checks as relocate_many.
pub fn relative(
  source : String,
  document_uri : String,
  destination_uri : String,
  mappings~ : ArrayView[(String, String)] = [],
  root? : String,
  expected? : ArrayView[Move],
  reject_collisions~ : Bool = false,
) -> String raise XspfError {
  let layout = relative_layout(destination_uri, root)
  if mappings.is_empty() {
    guard expected is None && !reject_collisions else {
      raise InvalidMapping(
        "review and collision checks require directory mappings",
      )
    }
    return rewrite_locations(source, document_uri, layout~)
  }
  rewrite_locations(
    source,
    document_uri,
    rules=directory_rules(mappings),
    expected?,
    reject_collisions~,
    layout~,
  )
}
