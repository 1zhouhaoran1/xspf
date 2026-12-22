# MoonXSPF · XSPF 播放列表检查与迁移

搬动歌单时，相对路径可能失效。音乐库换盘时，一首歌的本地路径需要更新，网络备用地址却要保留。MoonXSPF 提供 MoonBit 库和命令行工具，逐层解析 `xml:base`，列出待改地址，并在导出后重新解析歌单，核对曲目顺序、元数据和播放地址。

[Mooncakes 模块](https://mooncakes.io/docs/1zhouhaoran1/xspf) · [GitHub 源码](https://github.com/1zhouhaoran1/xspf) · [公开接口](https://github.com/1zhouhaoran1/xspf/blob/main/pkg.generated.mbti)

| 你要做的事 | 命令 | MoonBit 接口 |
| --- | --- | --- |
| 查看歌单，检查重复来源和迁移冲突 | `inspect`、`audit` | `inspect_playlist`、`audit_playlist` |
| 只移动歌单，音频留在原处 | `pin`、`copy`、`absolute` | `pin`、`absolute` |
| 移动音乐库，按预览更新来源 | `plan`、`relocate` | `plan_moves`、`relocate`，以及各自的 `_many` 版本 |
| 歌单和音频目录一起搬走 | `relative` | `relative` |
| 检查搬走后的文件 | `verify` | `verify_export` |

## 从示例开始

在源码仓库根目录运行。第一次构建前可以用 `moon update` 刷新依赖索引。`FILE` 是要读取的本地文件，后面的 URI 是**歌单原来的完整地址**，要包括文件名。两者可以指向不同位置。

```sh
moon run cmd/main -- inspect examples/demo.xspf file:///music/lists/demo.xspf
moon run cmd/main -- plan examples/demo.xspf file:///music/lists/demo.xspf file:///music/audio/ file:///backup/audio/
```

[示例歌单](examples/demo.xspf) 有两首歌、三个播放地址。`plan` 只列出第一首的第一个地址。`track` 和 `mirror` 从 1 开始编号。

```json
[
  {
    "track": 1,
    "mirror": 1,
    "original": "file:///music/audio/Evening%20Sky.ogg",
    "destination": "file:///backup/audio/Evening%20Sky.ogg"
  }
]
```

### 迁移前检查

同一份歌单可能重复使用一个地址。换盘时还可能发生另一种情况，两首原本指向不同录音的曲目会落到同一地址。用 `audit` 区分这两类情况。它只读歌单，不访问音频文件或网络。

```sh
moon run cmd/main -- audit examples/audit.xspf file:///music/lists/audit.xspf
moon run cmd/main -- audit examples/audit.xspf file:///music/lists/audit.xspf file:///music/audio/ file:///music/backup/ file:///music/unused/ file:///other/
```

[检查示例](examples/audit.xspf) 的第二条命令报告 4 首曲目、5 个候选地址。迁移将改动 2 首曲目的 3 个地址。

| JSON 字段 | 如何解读本例 |
| --- | --- |
| `without_locations` | 第 4 首有 1 个标识符，没有播放地址。 |
| `duplicates` | 第 3 首的第 2 个候选与第 1 个解析到同一地址。 |
| `mappings` | 两条规则按输入顺序列出，分别命中 3 次和 0 次。嵌套目录只给实际生效的规则计数。 |
| `collisions` | 第 2 首将迁入第 1 首已经使用的 `file:///music/backup/live.ogg`。报告列出受影响的全部候选，包括未迁移的地址。 |

不提供目录对时，`audit` 只检查原歌单。成功生成报告的退出码为 0，有风险也可读取完整 JSON。要让导出在发现新冲突时停止，给 `relocate` 加上 `--reject-collisions`。默认保留允许合并的行为。重复使用同一来源不算新冲突。判断基于 URI，查询和片段均参与比较。

### 保存预览并核对后导出

```sh
moon run cmd/main -- plan examples/demo.xspf file:///music/lists/demo.xspf file:///music/audio/ file:///backup/audio/ --output _build/moves.json
moon run cmd/main -- relocate examples/demo.xspf file:///music/lists/demo.xspf file:///music/audio/ file:///backup/audio/ --expect-plan _build/moves.json --reject-collisions --output _build/moved.xspf
moon run cmd/main -- inspect _build/moved.xspf file:///elsewhere/moved.xspf
```

| 曲目 | 候选地址 | 导出后解析到的 URI |
| --- | --- | --- |
| 1 · Evening Sky | 1 · 已迁移 | `file:///backup/audio/Evening%20Sky.ogg` |
| 2 · Finale | 1 · 本地 | `file:///music/archive/finale.flac` |
| 2 · Finale | 2 · 网络备用 | `https://radio.example/finale.flac` |

`--expect-plan` 会用本次输入重新计算迁移列表，逐项比较顺序、编号、原址和目标地址。预览过期或内容不符时会停止，输出文件不会创建。核对范围只包括迁移记录，单独修改曲名或未命中的地址不会使预览失效。省略此参数可以直接迁移。

`--output` 和 `copy` 都只新建文件，重复运行时请换用新文件名。请勿用 shell 重定向覆盖输入文件，shell 可能在程序读取前就清空它。

### 只移动歌单

```sh
moon run cmd/main -- pin examples/demo.xspf file:///music/lists/demo.xspf
moon run cmd/main -- copy examples/demo.xspf file:///music/lists/demo.xspf _build/copied.xspf
moon run cmd/main -- absolute examples/demo.xspf file:///music/lists/demo.xspf --output _build/absolute.xspf
```

`pin` 只固定根节点的 `xml:base`，保留原来的相对写法。`copy` 把同一结果写入新文件。遇到忽略 XML Base 的播放器，可以用 `absolute` 把所有播放地址写成绝对 URI。

### 把歌单和音乐一起带走

假设要把歌单放在备份目录的 `lists/`，并把第一首的音频放在同级的 `audio/`。使用上面 `plan` 保存的 `_build/moves.json`，导出一份可以跟随目录移动的歌单。

```sh
moon run cmd/main -- relative examples/demo.xspf file:///music/lists/demo.xspf file:///backup/lists/set.xspf file:///music/audio/ file:///backup/audio/ --root file:///backup/ --expect-plan _build/moves.json --reject-collisions --output _build/portable.xspf
moon run cmd/main -- inspect _build/portable.xspf file:///D:/Trip/lists/set.xspf
```

第三个位置参数 `file:///backup/lists/set.xspf` 是歌单计划存放的完整 URI。`--output` 只决定本次写入的本地路径。第一首写成 `../audio/Evening%20Sky.ogg`，整个目录复制到 `D:/Trip/` 后会指向 `file:///D:/Trip/audio/Evening%20Sky.ogg`。第二首的本地来源在备份目录外，仍指向 `file:///music/archive/finale.flac`，网络备用地址也保持不变。

- 音频已在目标目录时可以省略映射，只给 `relative` 提供输入文件、原歌单 URI 和新歌单 URI。提供映射时可以复用 `plan` 的结果。预览核对的是绝对目标地址。
- `--root` 是可选的目录 URI，须包含新歌单。只有该目录中的地址会尝试相对化。省略时会尝试转换所有可相对表示的地址，包括需要向上走多层的路径。
- 本地路径须在同一盘符，网络共享须在同一主机和共享名下。HTTP(S) 地址须协议、主机和显式端口一致。不同盘符、跨共享、带用户信息或包含重复斜杠、编码点段的路径保留绝对写法。Windows 本地文件 URI 按 [RFC 8089 附录 E.2.1](https://www.rfc-editor.org/rfc/rfc8089.html#appendix-E.2.1) 保留盘符，层层 `../` 不会越过盘根。
- 程序会移除歌单、曲目列表、曲目和播放地址上的 `xml:base`，按新位置核对导出结果。标准 URI 文本如标识符、封面、链接和归属信息会固定为原来解析到的地址，不参与目录映射。播放器扩展原文保持不变，扩展内部的相对引用由播放器解释。

### 核对实际文件

在上面的 `relative` 命令生成歌单后，运行下面的命令。前两个参数描述原文件及其 URI，后两个参数描述导出文件及其实际 URI。最后给出与预览相同的目录映射。

```sh
moon run cmd/main -- verify examples/demo.xspf file:///music/lists/demo.xspf _build/portable.xspf file:///backup/lists/set.xspf file:///music/audio/ file:///backup/audio/ --expect-plan _build/moves.json
```

```json
{
  "matches": true,
  "expected_tracks": 2,
  "actual_tracks": 2,
  "expected_locations": 3,
  "actual_locations": 3,
  "differences": []
}
```

如果目录已经移动到 `D:/Trip/`，将结果 URI 和映射目标一起改到新目录。旧预览只适用于旧目标。下面的命令按实际目录重新计算预期地址。

```sh
moon run cmd/main -- verify examples/demo.xspf file:///music/lists/demo.xspf _build/portable.xspf file:///D:/Trip/lists/set.xspf file:///music/audio/ file:///D:/Trip/audio/
```

- `verify` 分别解析两份文件，按顺序核对曲目、候选和标识符。它也检查版本、标题、创作者、专辑、曲序、时长、注解、日期、封面、链接、归属等标准字段。对 `pin`、`copy` 和 `absolute` 的结果可直接省略目录映射。
- 基址写法和相对路径可以不同，解析后的 URI 采用与迁移相同的比较规则。每个 XSPF `extension` 元素从开始到结束标记逐字比较，包括内部空白。报告不包含扩展内容。普通 XML 注释、处理指令和未识别元素不在核对范围内。
- 差异用 `kind` 区分 `added`、`removed` 和 `changed`。`field` 指明字段，`track` 与 `index` 从 1 开始。歌单级字段省略 `track`，候选地址用 `field: "location"` 和 `index` 定位。存在的数值以十进制字符串报告。

### 同时迁移多个目录

`plan` 和 `relocate` 均接受一组或多组「旧目录 新目录」。下例将 `audio/` 单独放到备份目录，其余 `music/` 下的地址转到 `offline/`。

```sh
moon run cmd/main -- plan examples/demo.xspf file:///music/lists/demo.xspf file:///music/ file:///offline/ file:///music/audio/ file:///backup/audio/
```

- 每个原始地址只匹配一次，最长的来源目录优先。交换参数组的顺序不影响结果。重复来源、同源同目标都会报错。
- 目录必须是以 `/` 结尾的绝对分层 URI，不能带查询、片段或 `.`、`..` 路径段。空格写成 `%20`，百分号写成 `%25`。Windows 路径请写成 `file:///C:/Music/`。
- 协议名和主机名忽略大小写。`file:/path` 和 `file:///path` 可相互匹配。路径按原样区分大小写和转义写法，`%2F` 不会被拆成目录分隔符，查询和片段随地址保留。
- 没有命中时 `plan` 返回 `[]`，`relocate` 报错。`relocate` 会把未命中的相对播放地址也写成绝对 URI，保持其解析结果。

## 在 MoonBit 项目中使用

在调用方模块中运行 `moon add 1zhouhaoran1/xspf`，再把 `"1zhouhaoran1/xspf"` 加入调用方 `moon.pkg` 的 `import` 列表。如果只在黑盒测试中使用，可写成 `import { "1zhouhaoran1/xspf", } for "test"`。以下示例可放入 `_test.mbt` 文件。

```moonbit
///|
test "review a move before export" {
  let source =
    #|<playlist version="1" xmlns="http://xspf.org/ns/0/">
    #|  <trackList><track><location>../audio/01.ogg</location></track></trackList>
    #|</playlist>
  let uri = "file:///music/lists/demo.xspf"
  let from = "file:///music/audio/"
  let to = "file:///backup/audio/"
  let moves = @xspf.plan_moves(source, uri, from, to)
  assert_eq(moves.length(), 1)
  assert_eq(moves[0].destination, "file:///backup/audio/01.ogg")
  let rules = [(from, to)]
  let audit = @xspf.audit_playlist(source, uri, mappings=rules)
  assert_true(audit.collisions.is_empty())
  let dest = "file:///backup/lists/set.xspf"
  let xml = @xspf.relative(
    source, uri, dest, mappings=rules, root="file:///backup/",
    expected=moves, reject_collisions=true,
  )
  let result = @xspf.inspect_playlist(xml, dest)
  assert_eq(result.tracks[0].locations, [moves[0].destination])
  let checked = @xspf.verify_export(
    source, uri, xml, dest, mappings=rules, expected=moves,
  )
  assert_true(checked.matches)
}
```

多目录版本 `plan_moves_many` 和 `relocate_many` 接受 `[(旧目录, 新目录), ...]`。`Move` 支持 JSON 编解码。调用方可匹配 `XspfError` 的 `InvalidPlaylist`、`InvalidUri`、`InvalidMapping`、`NoMatches`、`PlanMismatch` 和 `VerificationFailed`，区分输入错误、预览变化和导出复核失败。

## 输入与输出边界

- 读取 UTF-8 的 XSPF 0 和 1，支持名字空间前缀、各层 `xml:base`、注释和 CDATA，拒绝 DTD。版本 0 至少需要一首曲目，版本 1 可用空的 `trackList`。内置检查只覆盖常用结构。
- `inspect` 按文档顺序列出歌单与曲目的标题和创作者，以及曲目专辑、曲序、时长、全部播放地址和标识符。`track_num` 为正 Int32。`duration_ms` 为非负 Int64 毫秒，JSON 中编码为字符串。缺省的可选字段会省略。
- 工具只处理歌单，不搬动媒体文件，也不连接资源地址。`pin`、`absolute` 和 `relocate` 只调整根基址和必要的播放地址。`relative` 还会处理上述基址和 URI 元数据。扩展、注释与处理指令保留原文。已改写的 CDATA 可能变为转义文本。导出后仍可能含本机绝对地址，分享前请检查。
- 默认 `inspect`、`audit`、`plan`、`verify` 输出 JSON，`pin`、`absolute`、`relocate`、`relative` 输出 XML。写文件成功后会报告新路径。用 `moon run cmd/main -- --help` 查看完整用法，用 `--version` 查询版本。

| 退出码 | 含义 |
| --- | --- |
| `0` | 成功，包括 `audit` 生成包含提示的报告和 `verify` 核对一致。 |
| `1` | 输入、计划、迁移保护、导出复核或文件操作失败。错误写到标准错误流。 |
| `2` | 命令用法错误，标准错误流显示帮助。 |
| `3` | `verify` 完成核对并发现差异。JSON 报告仍会正常输出或保存到 `--output`。 |

## 如何验证

使用 MoonBit 1.0.0-rc1。库在 Wasm、Wasm GC、JavaScript 和原生后端测试，文件命令行支持 Wasm 和原生后端。以下对照脚本只用 Python 3 标准库，按 ElementTree 和 `urllib.parse.urljoin` 独立计算示例和生成歌单的预期地址，检查备用来源、冲突报告、预览一致性、二次搬迁、文件核对和拒绝覆盖。日常使用无需 Python。

```sh
moon check --target all --deny-warn
moon test --target all --deny-warn
moon build --target wasm --deny-warn
python tests/verify_cli.py --tracks 10000
```

Windows 原生验证可用以下命令，其他系统请换成本机生成的可执行文件路径。

```powershell
moon build --target native --release --deny-warn
python tests/verify_cli.py --binary ./_build/native/release/build/cmd/main/main.exe --tracks 10000
```

可选的 [互操作测试](tests/verify_interop.py) 在临时目录生成两段静音 WAV 和 XSPF 0、1 歌单，分别检查原文件、固定基址、绝对化、目录迁移、相对导出以及复制整个目录后的歌单。脚本支持单独或同时运行下列检查，要求 Python 3.10 以上。

- `python tests/verify_interop.py --schema-dir PATH` 需要 `lxml`。将 [Xiph 归档](https://downloads.xiph.org/websites/xspf.org/validation/) 的 `xspf-0_0.7.rng` 和 `xspf-1_0.7.rng` 放入 `PATH`。
- `python tests/verify_interop.py --vlc` 需要 `python-vlc` 和可加载的 LibVLC 3。只在本地解析曲目路径和顺序，不播放音频。两种检查都可加 `--binary` 选用原生程序。

## 参考与许可

依据 [XSPF](https://www.xspf.org/spec)、[XML Base](https://www.w3.org/TR/xmlbase/)、[RFC 3986](https://www.rfc-editor.org/rfc/rfc3986) 和 [RFC 8089](https://www.rfc-editor.org/rfc/rfc8089)。直接依赖 [Milky2018/xml 0.6.1](https://mooncakes.io/docs/Milky2018/xml) 与 [moonbitstack/moonurl 0.3.2](https://mooncakes.io/docs/moonbitstack/moonurl)。本项目与两项依赖均采用 [Apache-2.0](LICENSE) 许可证。
