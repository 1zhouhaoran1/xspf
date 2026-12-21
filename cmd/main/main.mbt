///|
let usage =
  #|MoonXSPF — inspect or relocate an XSPF playlist
  #|  inspect  FILE ORIGINAL_URI [--output NEW_FILE]
  #|  pin      FILE ORIGINAL_URI [--output NEW_FILE]
  #|  copy     FILE ORIGINAL_URI NEW_FILE
  #|  absolute FILE ORIGINAL_URI [--output NEW_FILE]
  #|  plan     FILE ORIGINAL_URI OLD_DIR NEW_DIR [OLD_DIR NEW_DIR ...] [--output NEW_FILE]
  #|  relocate FILE ORIGINAL_URI OLD_DIR NEW_DIR [OLD_DIR NEW_DIR ...]
  #|           [--expect-plan PLAN_JSON] [--output NEW_FILE]
  #|Use the original playlist URI, e.g. file:///media/lists/demo.xspf.
  #|Directory URIs must end with /. The longest matching source wins once.
  #|plan lists 1-based track and mirror numbers. --expect-plan checks every move.
  #|Default output is JSON for inspect and plan, XML for pin, absolute and relocate.
  #|copy and --output create a new file and never overwrite an existing one.

///|
priv enum Operation {
  Inspect
  Pin
  Absolute
  Plan(Array[(String, String)])
  Relocate(Array[(String, String)], String?)
}

///|
priv struct Command {
  operation : Operation
  input : String
  uri : String
  output : String?
}

///|
fn parse_args(args : ArrayView[String]) -> Command? {
  if args is ["copy", input, uri, output] && !output.has_prefix("--") {
    return Some({ operation: Pin, input, uri, output: Some(output), })
  }
  guard args is [verb, input, uri, ..] && (args.length() - 3) % 2 == 0 else {
    return None
  }
  let mut output = None
  let mut plan = None
  let pairs = []
  for i = 3; i < args.length(); i = i + 2 {
    let key = args[i]
    let value = args[i + 1]
    guard !value.has_prefix("--") else { return None }
    match key {
      "--output" if output is None => output = Some(value)
      "--expect-plan" if verb == "relocate" && plan is None =>
        plan = Some(value)
      _ if verb is ("plan" | "relocate") && !key.has_prefix("--") =>
        pairs.push((key, value))
      _ => return None
    }
  }
  let operation : Operation = match verb {
    "inspect" => Inspect
    "pin" => Pin
    "absolute" => Absolute
    "plan" if !pairs.is_empty() => Plan(pairs)
    "relocate" if !pairs.is_empty() => Relocate(pairs, plan)
    _ => return None
  }
  Some({ operation, input, uri, output, })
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
async fn run(args : ArrayView[String]) -> Unit {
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
  let result = match command.operation {
    Inspect => {
      let playlist = @xspf.inspect_playlist(source, uri)
      ToJson::to_json(playlist).stringify(indent=2) + "\n"
    }
    Pin => @xspf.pin(source, uri)
    Absolute => @xspf.absolute(source, uri)
    Plan(pairs) => {
      let moves = @xspf.plan_moves_many(source, uri, pairs)
      ToJson::to_json(moves).stringify(indent=2) + "\n"
    }
    Relocate(pairs, Some(path)) => {
      let expected = parse_plan(@fs.read_text(path))
      @xspf.relocate_many(source, uri, pairs, expected~)
    }
    Relocate(pairs, None) => @xspf.relocate_many(source, uri, pairs)
  }
  match command.output {
    None => @stdio.stdout.text.write(result)
    Some(output) => {
      @fs.write_text(output, result, create_mode=CreateNew)
      println("Created \{output}")
    }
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
