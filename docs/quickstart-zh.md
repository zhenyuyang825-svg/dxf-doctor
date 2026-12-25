# DXF Doctor 中文使用与技术说明

## 1. 这个工具做什么

DXF Doctor 是一款使用 MoonBit 编写的只读 CAD 图纸检查器。输入一份文本型 DXF，输出可定位到原文件行号的检查报告。它不替用户修改图纸，不自动删除图层或标注，也不把可能存在的问题说成已经确定的工程错误。

## 2. 从零运行

1. 安装 [MoonBit 官方工具链](https://www.moonbitlang.com/download)。本项目已验证的版本为 moon 0.1.20261218、moonc v1.0.0-rc3+59b6157b9。用 `moon version --all` 查看版本。
2. 在项目根目录执行：

```powershell
moon check
moon test
python tests/cli_smoke.py
```

3. 检查合成示例。这个命令要求 CUT 图层至少有 6 个标注记录：

```powershell
moon run --target wasm cmd/main -- examples/synthetic-dimensions.dxf --expect-dimensions CUT 6 --format json | Set-Content -Encoding utf8 report.json
moon run --target wasm cmd/main -- examples/synthetic-dimensions.dxf --expect-dimensions CUT 6 --format markdown
```

Linux/macOS 可以使用 `> report.json` 保存标准输出，Python 命令可改为 `python3`。不需要真实工程图纸或 C 编译器。只看界面时，直接打开 [报告查看器](../web/report-viewer.html)，导入项目附带的 [真实 CLI JSON 样例](../examples/reports/synthetic-dimensions.json)。这不等于从浏览器执行检查；浏览器只展示已生成的报告。

### 示例输出如何读

这个合成样例包含 5 个顶层 DIMENSION 记录。报告包含两个 P2 警告、无 error：

- DXF-DIM-001：B 记录与另一条完整、同布局标注近似重复；这是候选，不是删除依据。
- DXF-DIM-002：用户明确要求至少 6 条 CUT 标注记录，实际为 5 条；不能因此推断具体哪个位置遗漏了尺寸。

可以查看同一次配置生成的 [Markdown 样例](../examples/reports/synthetic-dimensions.md)。JSON 和 Markdown 来自同一份结构化报告，问题顺序、等级和数量一致。输入文件不变。

## 3. 架构与设计原因

```text
文本 DXF
  ↓ tokenizer.mbt：读取组码/值，保留 1 起始行号
  ↓ sections.mbt：识别 SECTION / ENDSEC / EOF
  ↓ entities.mbt、layers.mbt：提取实体记录与图层表
  ↓ rules.mbt、dimensions.mbt：检查显式线宽、图层、保守尺寸规则
  ↓ report.mbt：统一问题模型、计数、定位、JSON/Markdown
  ↓ cmd/main/main.mbt：参数、只读输入、退出码
  ↓ web/report-viewer.html：离线查看 JSON
```

重要选择：

- **组码解析**：DXF 的文本格式以组码和值成对存储。保留原始内容、原始行号，把词法、结构和领域判断分开，便于测试与定位。
- **保守规则**：未使用图层只给信息；默认不强制图层命名前缀、不猜缺失标注。重复尺寸仅比较有限明确子集。遇到结构异常，会抑制依赖可靠结构的推断。
- **同源报告**：先产生结构化问题列表，再序列化，不让两种报告各自执行规则；报告含证据、问题位置和建议。
- **性能与可复现**：大批结构诊断使用按行号建立的索引，避免每个问题扫描整份图纸；重复尺寸比较限制候选数量。固定 SDK 版本的 GitHub CI 自动运行检查和回归测试。

## 4. 常用参数

| 参数 | 作用 |
| --- | --- |
| `--format json\|markdown` | 报告格式，默认 JSON |
| `--allow-layer NAME` | 豁免指定普通图层，可重复 |
| `--layer-prefix PREFIX` | 用户自定义图层前缀，可重复，不设置则不检查 |
| `--dimension-tolerance VALUE` | 重复尺寸候选比较绝对容差，默认 0.000001 绘图单位 |
| `--expect-dimensions LAYER MIN` | 指定图层最少标注记录数，可重复 |
| `--help` | 显示帮助 |

退出码：0 表示没有 error（可以存在 warning/info）；1 表示报告存在 error；2 表示参数或读取/处理失败。

## 5. 如何验收

- MoonBit 单元测试：解析器、规则、报告，以及 1000 条结构诊断的行号核对。
- Python CLI 回归：真实运行 MoonBit 命令，覆盖正常/异常合成图纸、参数、退出码、报告一致性、输入 SHA-256 不变。
- 浏览器回归（Windows Chrome）：`pwsh -File tests/run-report-viewer-smoke.ps1 -CliReportPath report.json`。检查筛选、输入验证、恶意文本安全展示、真实 CLI 文件导入。
- [公开 CI 运行记录](https://github.com/zhenyuyang825-svg/dxf-doctor/actions) 可核对实际提交与结果；本机通过不代替云端通过。
- 项目 MIT 许可；DXF 规则依据及各模块协作记录见 [README](../README.md)。

## 6. 已知限制

目前面向文本型 DXF（UTF-8 读取；旧版非 UTF-8 编码未完整验收）。二进制 DXF、DWG 不支持；不重建几何、不展开块、不验证完整工程制图标准。尺寸比较只针对已支持的完整顶层线性/对齐标注；标注数量要求由用户提供。不要将输出视为移除对象、图纸安全或工程验收的证明。处理超大文件的资源上限尚未全面测试。 图层名只确定支持 ASCII 字母大小写折叠；非 ASCII 字符保持原样，未匹配的非 ASCII 图层不报未用或前缀违规，非 ASCII 图层标注数量不足只作信息提示，请在 CAD 中人工复核名称等价性。组码 999 注释不会干扰 SECTION 名及 EOF 判断，二进制文件只提示不支持格式。

建议先用本项目的合成图纸复现，再将报告作为人工复核的辅助。请自行理解和运行上述步骤；不要把本说明当作比赛申报书。
