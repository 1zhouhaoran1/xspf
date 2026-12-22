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
      ["audit", "file", "uri", "old"],
      ["audit", "file", "uri", "--reject-collisions"],
      ["relocate", "file", "uri", "--reject-collisions"],
      ["plan", "file", "uri", "a", "b", "--reject-collisions"],
      [
        "relocate", "file", "uri", "a", "b", "--reject-collisions", "--reject-collisions",
      ],
      ["relocate", "file", "uri", "--output", "--reject-collisions", "a", "b"],
    ] {
    assert_true(parse_args(args) is None)
  }
}

///|
test "audit accepts optional mappings, collision protection is independent of review order" {
  guard parse_args(["audit", "file", "uri"]) is Some(plain) else {
    fail("audit")
  }
  assert_true(plain.operation is Audit([]))
  guard parse_args(["audit", "file", "uri", "a", "b", "--output", "report"])
    is Some(mapped) else {
    fail("mapped audit")
  }
  assert_true(mapped.operation is Audit([("a", "b")]))
  assert_eq(mapped.output, Some("report"))
  for
    tail in [
      ["--reject-collisions", "a", "b", "--expect-plan", "changes"],
      ["a", "b", "--reject-collisions", "--expect-plan", "changes"],
      ["--expect-plan", "changes", "a", "b", "--reject-collisions"],
    ] {
    let args = ["relocate", "file", "uri", ..tail]
    guard parse_args(args) is Some(run) else { fail("strict relocation") }
    assert_true(run.operation is Relocate([("a", "b")], Some("changes")))
    assert_true(run.reject_collisions)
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

///|
test "relative needs the output URI and accepts only paired mappings and known flags" {
  guard parse_args(["relative", "input", "src", "dest"]) is Some(plain) else {
    fail("plain relative")
  }
  assert_true(plain.operation is Relative("dest", [], None, None))
  guard parse_args([
      "relative", "input", "src", "dest", "--root", "root", "--output", "out", "--expect-plan",
      "changes", "--reject-collisions", "old", "new",
    ])
    is Some(cmd) else {
    fail("reviewed relative")
  }
  assert_true(
    cmd.operation
    is Relative("dest", [("old", "new")], Some("root"), Some("changes")),
  )
  assert_true(cmd.reject_collisions)
  assert_eq(cmd.output, Some("out"))
  for
    args in [
      ["relative", "input", "src"],
      ["relative", "input", "src", "--output", "out"],
      ["relative", "input", "src", "dest", "old"],
      ["relative", "input", "src", "dest", "--root", "root", "--root", "other"],
      ["relative", "input", "src", "dest", "--expect-plan", "changes"],
      ["relative", "input", "src", "dest", "--reject-collisions"],
      ["relative", "input", "src", "dest", "a", "--root", "b"],
      ["relocate", "input", "src", "old", "new", "--root", "unused"],
      ["plan", "input", "src", "old", "new", "--root", "unused"],
      ["inspect", "input", "src", "--root", "unused"],
    ] {
    assert_true(parse_args(args) is None)
  }
}

///|
test "verify requires both file and URI pairs, and can check a previous plan" {
  guard parse_args([
      "verify", "a", "old", "b", "new", "src", "dst", "--expect-plan", "review",
    ])
    is Some(command) else {
    fail("verify")
  }
  assert_true(
    command.operation is Verify("b", "new", [("src", "dst")], Some("review")),
  )
  for
    args in [
      ["verify", "a", "old"],
      ["verify", "a", "old", "b"],
      ["verify", "a", "old", "b", "--output", "new"],
      ["verify", "a", "old", "b", "new", "src"],
      ["verify", "a", "old", "b", "new", "--expect-plan", "review"],
      ["verify", "a", "old", "b", "new", "src", "dst", "--reject-collisions"],
    ] {
    assert_true(parse_args(args) is None)
  }
}

///|
test "simple commands accept output files and reject misplaced options" {
  guard parse_args(["inspect", "file", "uri", "--output", "summary.json"])
    is Some(inspect) else {
    fail("inspect")
  }
  assert_true(inspect.operation is Inspect)
  assert_eq(inspect.output, Some("summary.json"))
  guard parse_args(["pin", "file", "uri"]) is Some(pin) else { fail("pin") }
  assert_true(pin.operation is Pin)
  assert_eq(pin.output, None)
  guard parse_args(["absolute", "file", "uri"]) is Some(absolute) else {
    fail("absolute")
  }
  assert_true(absolute.operation is Absolute)
  for
    args in [
      ["inspect"],
      ["pin", "file"],
      ["copy", "--output", "uri", "foo"],
      ["inspect", "file", "--output", "report"],
    ] {
    assert_true(parse_args(args) is None)
  }
}
