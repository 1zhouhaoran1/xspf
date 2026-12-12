///|
let usage =
  #|MoonXSPF — inspect or relocate an XSPF playlist
  #|  inspect FILE ORIGINAL_URI
  #|  pin     FILE ORIGINAL_URI
  #|  copy    FILE ORIGINAL_URI NEW_FILE
  #|  absolute FILE ORIGINAL_URI
  #|  plan     FILE ORIGINAL_URI OLD_DIR_URI NEW_DIR_URI
  #|  relocate FILE ORIGINAL_URI OLD_DIR_URI NEW_DIR_URI
  #|Use the original playlist URI, e.g. file:///media/lists/demo.xspf.
  #|Directory URIs must end with /. plan prints JSON with 1-based positions.
  #|pin, absolute and relocate write XML to stdout. copy never overwrites.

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
    ["absolute", input, uri] =>
      @stdio.stdout.text.write(@xspf.absolute(@fs.read_text(input), uri))
    ["plan", input, uri, from, to] => {
      let moves = @xspf.plan_moves(@fs.read_text(input), uri, from, to)
      println(ToJson::to_json(moves).stringify(indent=2))
    }
    ["relocate", input, uri, from, to] =>
      @stdio.stdout.text.write(
        @xspf.relocate(@fs.read_text(input), uri, from, to),
      )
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
