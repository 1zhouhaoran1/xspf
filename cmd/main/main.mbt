///|
let usage =
  #|MoonXSPF — inspect or relocate an XSPF playlist
  #|  inspect FILE ORIGINAL_URI
  #|  pin     FILE ORIGINAL_URI
  #|  copy    FILE ORIGINAL_URI NEW_FILE
  #|Use the original playlist URI, e.g. file:///media/lists/demo.xspf.
  #|pin writes XML to stdout. copy creates a new file and refuses to overwrite.

///|
async fn run(args : ArrayView[String]) -> Unit {
  match args {
    [] | ["--help"] | ["-h"] | ["help"] => println(usage)
    ["inspect", input, uri] => {
      let result = @xspf.inspect_playlist(@fs.read_text(input), uri)
      println(ToJson::to_json(result).stringify(indent=2))
    }
    ["pin", input, uri] =>
      @stdio.stdout.text.write(@xspf.pin(@fs.read_text(input), uri))
    ["copy", input, uri, output] => {
      let result = @xspf.pin(@fs.read_text(input), uri)
      @fs.write_text(output, result, create_mode=CreateNew)
      println("Created \{output}")
    }
    _ => {
      @stdio.stderr.text.write(usage + "\n")
      @env.exit(2)
    }
  }
}

///|
async fn main {
  run(@env.args()[1:]) catch {
    err => {
      @stdio.stderr.text.write("\{err}\n")
      @env.exit(1)
    }
  }
}
