# MoonXSPF · XSPF 播放列表检查与迁移

播放列表改了位置，或整个音乐库换了磁盘时，MoonXSPF 可先列出受影响的曲目，再按 URI 目录改写媒体地址。它会解析每层 `xml:base`，保留曲目顺序、备用地址和播放器扩展。

## 运行示例

模块 `1zhouhaoran1/xspf`。已用 MoonBit 1.0.0-rc1 验证 Wasm 与 Windows 原生后端。在项目根目录运行以下命令，输出重定向请使用新路径。首次构建前可用 `moon update` 刷新依赖索引，再执行 `moon build`。

```sh
moon run cmd/main -- inspect examples/demo.xspf file:///music/lists/demo.xspf
moon run cmd/main -- pin examples/demo.xspf file:///music/lists/demo.xspf
moon run cmd/main -- copy examples/demo.xspf file:///music/lists/demo.xspf _build/copied.xspf
moon run cmd/main -- inspect _build/copied.xspf file:///other/copied.xspf
moon run cmd/main -- absolute examples/demo.xspf file:///music/lists/demo.xspf
moon run cmd/main -- plan examples/demo.xspf file:///music/lists/demo.xspf file:///music/audio/ file:///backup/audio/
moon run cmd/main -- relocate examples/demo.xspf file:///music/lists/demo.xspf file:///music/audio/ file:///backup/audio/
```

只移动清单时，第一首歌仍指向 `file:///music/audio/Evening%20Sky.ogg`。`copy` 只创建新文件，重复演示时请换用另一个输出名。最后两条命令预览并改写第一首歌的位置，新地址是 `file:///backup/audio/Evening%20Sky.ogg`，第二首保留原来的本地和 HTTPS 地址。

## 行为与边界

- 传入的 URI 必须表示原始播放列表文件，包含文件名。支持根节点和子节点的 `xml:base`、相对路径、名字空间前缀和常见曲目元数据。地址解析采用 RFC 3986。
- `pin` 只在根节点插入或替换 `xml:base`，保留曲目的原始写法。`copy` 将同一结果写入新文件，不覆盖旧文件。如果播放器忽略 XML Base，可用 `absolute` 将每个曲目位置写成绝对 URI。
- `plan` 的 `track` 与 `mirror` 分别是从 1 开始的曲目和候选地址编号。`relocate` 把所有播放位置写成绝对 URI，并只迁移匹配旧目录的地址。没有命中时预览返回 `[]`，改写命令报错。这个过程不移动媒体文件，也不会访问链接。
- 新旧目录都必须是以 `/` 结尾的绝对分层 URI，不能带查询参数或片段。空格写成 `%20`，文件夹名中的百分号写成 `%25`。每个 `%` 后必须紧跟两位十六进制数字。
- 除 `copy` 外，改写命令都向标准输出写入 XML。输出会重新解析并核对。未改动的扩展标记、注释和标识符原样保留。改写后的媒体位置可能从 CDATA 变成转义后的文本。为保持其他相对引用，输出中的根基址仍可能含原目录，分享前请检查。
- 只处理 UTF-8 的 XSPF 0/1 常见结构，拒绝 DTD。检查器不执行完整 Relax NG 校验，不保证播放器对扩展的兼容性。`duration` 以毫秒为单位，接受 Int64 范围内的非负十进制整数，如 `195000`。JSON 中的时长编码为字符串。

完整命令帮助可用 `moon run cmd/main -- --help` 查看。命令名或参数数量有误时退出码为 `2`，输入无效或文件操作失败时为 `1`。失败时错误写入标准错误流，标准输出为空。

## 如何验证

```sh
moon check --deny-warn
moon test --deny-warn
moon build --target wasm --deny-warn
python tests/verify_cli.py
```

验证脚本用 Python 标准库 ElementTree 和 `urllib.parse.urljoin` 计算多层基址下的播放位置，检查四组迁移、备用地址、扩展内容、重复操作和拒绝覆盖。只需 Python 3。 验证脚本仅用于测试，日常使用无需 Python。原生环境可另跑 `moon test --target native --deny-warn`。

要对照 Windows 原生可执行文件，可再运行以下两条命令。其他系统使用本机生成的可执行文件路径。

```powershell
moon build --target native --release --deny-warn
python tests/verify_cli.py --binary ./_build/native/release/build/cmd/main/main.exe
```

## 参考与许可

参考 [XSPF 规范](https://www.xspf.org/spec)、[XML Base](https://www.w3.org/TR/xmlbase/) 和 [RFC 3986](https://www.rfc-editor.org/rfc/rfc3986)。直接依赖 [Milky2018/xml 0.6.1](https://mooncakes.io/docs/Milky2018/xml) 与 [moonbitstack/moonurl 0.3.2](https://mooncakes.io/docs/moonbitstack/moonurl)，二者均采用 Apache-2.0。

主要逻辑由 MoonBit 实现，示例数据随仓库提供。项目采用 [Apache-2.0](LICENSE)。
