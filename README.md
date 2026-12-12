# MoonXSPF · XSPF 播放列表检查与迁移

把播放列表复制到另一个目录，原来的相对位置就可能失效。MoonXSPF 会先算出每首曲目的绝对地址，再把原来的基准 URI 固定在根元素上，保留顺序、备用地址和播放器扩展。

## 运行示例

模块 `1zhouhaoran1/xspf`。已用 MoonBit 1.0.0-rc1 验证 Wasm 与 Windows 原生后端。在项目根目录运行以下命令。首次构建前可用 `moon update` 刷新依赖索引，再执行 `moon build`。

```sh
moon run cmd/main -- inspect examples/demo.xspf file:///music/lists/demo.xspf
moon run cmd/main -- pin examples/demo.xspf file:///music/lists/demo.xspf
moon run cmd/main -- copy examples/demo.xspf file:///music/lists/demo.xspf _build/copied.xspf
moon run cmd/main -- inspect _build/copied.xspf file:///other/copied.xspf
```

第一首歌始终指向 `file:///music/audio/Evening%20Sky.ogg`，第二首同时保留本地和 HTTPS 地址。`pin` 将 XML 写到标准输出，`copy` 只创建新文件。重复演示时使用另一个输出名。

## 行为与边界

- 传入的 URI 必须表示原始播放列表文件，包含文件名。支持根节点和子节点的 `xml:base`、相对路径、名字空间前缀和常见曲目元数据。地址解析采用 RFC 3986。
- 只在根节点的源文本中插入或替换 `xml:base`，再重读并核对曲目。依赖播放器正确支持 XML Base。没有复制音频文件，也不会下载链接内容。
- 只处理 UTF-8 的 XSPF 0/1 常见结构，拒绝 DTD。检查器不执行完整 Relax NG 校验，不保证播放器对扩展的兼容性。JSON 中的毫秒时长按 Int64 编码为字符串。

完整命令帮助可用 `moon run cmd/main -- --help` 查看。无效参数或输入返回非零退出码，错误写入标准错误流。

## 如何验证

```sh
moon check --deny-warn
moon test --deny-warn
moon build --target wasm --deny-warn
python tests/verify_cli.py
```

验证脚本用 Python 标准库 ElementTree 与 `urllib.parse.urljoin` 独立计算四组列表地址，检查扩展节点、重复迁移和拒绝覆盖。只需 Python 3。 验证脚本仅用于测试，日常使用无需 Python。原生环境可另跑 `moon test --target native --deny-warn`。

## 参考与许可

参考 [XSPF 规范](https://www.xspf.org/spec)、[XML Base](https://www.w3.org/TR/xmlbase/) 和 [RFC 3986](https://www.rfc-editor.org/rfc/rfc3986)。直接依赖 [Milky2018/xml 0.6.1](https://mooncakes.io/docs/Milky2018/xml) 与 [moonbitstack/moonurl 0.3.2](https://mooncakes.io/docs/moonbitstack/moonurl)，二者均采用 Apache-2.0。

主要逻辑由 MoonBit 实现，示例数据随仓库提供。项目采用 [Apache-2.0](LICENSE)。
