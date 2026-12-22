///|
let version = "0.3.0"

///|
let usage =
  #|MoonXSPF — inspect, relocate and verify XSPF playlists
  #|  inspect  FILE ORIGINAL_URI [--output NEW_FILE]
  #|  audit    FILE ORIGINAL_URI [OLD_DIR NEW_DIR ...] [--output NEW_FILE]
  #|  pin      FILE ORIGINAL_URI [--output NEW_FILE]
  #|  copy     FILE ORIGINAL_URI NEW_FILE
  #|  absolute FILE ORIGINAL_URI [--output NEW_FILE]
  #|  plan     FILE ORIGINAL_URI OLD_DIR NEW_DIR [OLD_DIR NEW_DIR ...] [--output NEW_FILE]
  #|  relocate FILE ORIGINAL_URI OLD_DIR NEW_DIR [OLD_DIR NEW_DIR ...]
  #|           [--expect-plan PLAN_JSON] [--reject-collisions] [--output NEW_FILE]
  #|  relative FILE ORIGINAL_URI DESTINATION_URI [OLD_DIR NEW_DIR ...]
  #|           [--root DIR_URI] [--expect-plan PLAN_JSON] [--reject-collisions]
  #|           [--output NEW_FILE]
  #|  verify   FILE ORIGINAL_URI EXPORTED_FILE EXPORTED_URI [OLD_DIR NEW_DIR ...]
  #|           [--expect-plan PLAN_JSON] [--output NEW_FILE]
  #|  --version
  #|Use the original playlist URI, e.g. file:///media/lists/demo.xspf.
  #|Directory URIs must end with /. The longest matching source wins once.
  #|plan lists 1-based track and mirror numbers. --expect-plan checks every move.
  #|audit reports missing locations, duplicate mirrors, rule usage and collisions.
  #|--reject-collisions refuses to combine distinct source URIs at one target.
  #|relative uses the new playlist file URI. --root limits paths to a shared folder.
  #|--expect-plan and --reject-collisions require at least one directory pair.
  #|verify exits 0 for a match and 3 for differences. Both include a JSON report.
  #|inspect, audit, plan and verify write JSON. Playlist exports write XML.
  #|copy and --output create a new file and never overwrite an existing one.

///|
priv enum Operation {
  Inspect
  Audit(Array[(String, String)])
  Pin
  Absolute
  Plan(Array[(String, String)])
  Relocate(Array[(String, String)], String?)
  Relative(String, Array[(String, String)], String?, String?)
  Verify(String, String, Array[(String, String)], String?)
}

///|
priv struct Command {
  operation : Operation
  input : String
  uri : String
  output : String?
  reject_collisions : Bool
}

///|
fn parse_args(args : ArrayView[String]) -> Command? {
  guard args is [verb, input, uri, ..] &&
    !input.has_prefix("--") &&
    !uri.has_prefix("--") else {
    return None
  }
  if args is ["copy", _, _, output] && !output.has_prefix("--") {
    return Some({
      operation: Pin,
      input,
      uri,
      output: Some(output),
      reject_collisions: false,
    })
  }
  let mut output = None
  let mut plan = None
  let mut root = None
  let mut reject_collisions = false
  let pairs = []
  let mut i = match verb {
    "relative" => 4
    "verify" => 5
    _ => 3
  }
  guard i <= args.length() else { return None }
  for arg in args[3:i] {
    if arg.has_prefix("--") {
      return None
    }
  }
  while i < args.length() {
    let key = args[i]
    if key == "--reject-collisions" {
      guard verb is ("relocate" | "relative") && !reject_collisions else {
        return None
      }
      reject_collisions = true
      i += 1
      continue
    }
    guard i + 1 < args.length() else { return None }
    let value = args[i + 1]
    guard !value.has_prefix("--") else { return None }
    match key {
      "--output" if output is None => output = Some(value)
      "--root" if verb == "relative" && root is None => root = Some(value)
      "--expect-plan" if verb is ("relocate" | "relative" | "verify") &&
        plan is None => plan = Some(value)
      _ if verb is ("audit" | "plan" | "relocate" | "relative" | "verify") &&
        !key.has_prefix("--") => pairs.push((key, value))
      _ => return None
    }
    i += 2
  }
  if pairs.is_empty() && (plan is Some(_) || reject_collisions) {
    return None
  }
  let operation : Operation = match verb {
    "inspect" => Inspect
    "audit" => Audit(pairs)
    "pin" => Pin
    "absolute" => Absolute
    "plan" if !pairs.is_empty() => Plan(pairs)
    "relocate" if !pairs.is_empty() => Relocate(pairs, plan)
    "relative" => Relative(args[3], pairs, root, plan)
    "verify" => Verify(args[3], args[4], pairs, plan)
    _ => return None
  }
  Some({ operation, input, uri, output, reject_collisions, })
}

///|
priv suberror InvalidPlan

///|
fn parse_plan(text : String) -> Array[@xspf.Move] raise InvalidPlan {
  let input = text.strip_prefix("\u{FEFF}").unwrap_or(text[:])
  let json = @json.parse(input, reject_duplicate_keys=true) catch {
    _ => raise InvalidPlan
  }
  let moves : Array[@xspf.Move] = @json.from_json(json) catch {
    _ => raise InvalidPlan
  }
  // Reject unknown fields instead of silently accepting a different format.
  guard ToJson::to_json(moves) == json else { raise InvalidPlan }
  moves
}

///|
async fn read_plan(plan : String?) -> ArrayView[@xspf.Move]? {
  match plan {
    Some(path) => Some(parse_plan(@fs.read_text(path))[:])
    None => None
  }
}

///|
async fn run(args : ArrayView[String]) -> Unit {
  if args is ["--version"] {
    println("MoonXSPF \{version}")
    return
  }
  if args is ([] | ["--help"] | ["-h"] | ["help"]) {
    println(usage)
    return
  }
  guard parse_args(args) is Some(command) else {
    @stdio.stderr.text.write(usage + "\n")
    @env.exit(2)
  }
  let source = @fs.read_text(command.input)
  let uri = command.uri
  let mut mismatch = false
  let result = match command.operation {
    Inspect => {
      let playlist = @xspf.inspect_playlist(source, uri)
      ToJson::to_json(playlist).stringify(indent=2) + "\n"
    }
    Audit(pairs) => {
      let report = @xspf.audit_playlist(source, uri, mappings=pairs)
      ToJson::to_json(report).stringify(indent=2) + "\n"
    }
    Pin => @xspf.pin(source, uri)
    Absolute => @xspf.absolute(source, uri)
    Plan(pairs) => {
      let moves = @xspf.plan_moves_many(source, uri, pairs)
      ToJson::to_json(moves).stringify(indent=2) + "\n"
    }
    Relocate(pairs, plan) => {
      let expected = read_plan(plan)
      @xspf.relocate_many(
        source,
        uri,
        pairs,
        expected?,
        reject_collisions=command.reject_collisions,
      )
    }
    Relative(destination, pairs, root, plan) => {
      let expected = read_plan(plan)
      @xspf.relative(
        source,
        uri,
        destination,
        mappings=pairs,
        root?,
        expected?,
        reject_collisions=command.reject_collisions,
      )
    }
    Verify(path, destination, pairs, plan) => {
      let expected = read_plan(plan)
      let report = @xspf.verify_export(
        source,
        uri,
        @fs.read_text(path),
        destination,
        mappings=pairs,
        expected?,
      )
      mismatch = !report.matches
      ToJson::to_json(report).stringify(indent=2) + "\n"
    }
  }
  match command.output {
    None => @stdio.stdout.text.write(result)
    Some(output) => {
      @fs.write_text(output, result, create_mode=CreateNew)
      println("Created \{output}")
    }
  }
  if mismatch {
    @env.exit(3)
  }
}

///|
async fn main {
  run(@env.args()[1:]) catch {
    InvalidPlan => {
      @stdio.stderr.text.write("expected a JSON array produced by plan\n")
      @env.exit(1)
    }
    err => {
      @stdio.stderr.text.write("\{err}\n")
      @env.exit(1)
    }
  }
}
