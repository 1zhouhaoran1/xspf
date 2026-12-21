///|
test "parse pairs in source order and distinguish copy from reviewed relocation" {
  let args = [
    "relocate", "set.xspf", "file:///set.xspf", "file:///old/", "file:///new/", "--output",
    "new set.xspf", "file:///other/", "file:///more/", "--expect-plan", "changes.json",
  ]
  guard parse_args(args) is Some(cmd) else { fail("missing command") }
  assert_eq(cmd.output, Some("new set.xspf"))
  assert_eq(cmd.input, "set.xspf")
  assert_eq(cmd.uri, "file:///set.xspf")
  guard cmd.operation is Relocate(pairs, Some("changes.json")) else {
    fail("missing reviewed relocation")
  }
  assert_true(
    pairs ==
    [("file:///old/", "file:///new/"), ("file:///other/", "file:///more/")],
  )
  guard parse_args(["copy", "set.xspf", "file:///set.xspf", "new.xspf"])
    is Some(copy) else {
    fail("missing copy")
  }
  assert_true(copy.operation is Pin)
  assert_eq(copy.output, Some("new.xspf"))
}

///|
test "usage errors are detected before accessing any file" {
  for
    args in [
      ["unknown", "file", "uri"],
      ["plan", "file", "uri"],
      ["relocate", "file", "uri", "from"],
      ["absolute", "file", "uri", "--output"],
      ["inspect", "file", "uri", "--output", "--output"],
      ["pin", "file", "uri", "--output", "a", "--output", "b"],
      ["plan", "file", "uri", "from", "to", "--expect-plan", "old"],
      ["copy", "file", "uri", "--output"],
    ] {
    assert_true(parse_args(args) is None)
  }
}

///|
test "read an exact move array, rejecting duplicate keys, extra fields and malformed numbers" {
  let json = "[{\"track\":1,\"mirror\":2,\"original\":\"a\",\"destination\":\"b\"}]"
  let moves = parse_plan("\u{FEFF}" + json + "\r\n")
  assert_eq(moves.length(), 1)
  assert_eq(moves[0].track, 1)
  assert_eq(moves[0].mirror, 2)
  for
    bad in [
      json.replace(old="1,", new="0,\"track\":1,"),
      json.replace(old="1,", new="1,\"extra\":12,"),
      json.replace(old="1,", new="1.25,"),
      "null",
      "[",
      "{}",
    ] {
    assert_true((Some(parse_plan(bad)) catch { InvalidPlan => None }) is None)
  }
}
