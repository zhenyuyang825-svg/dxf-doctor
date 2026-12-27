# dxf-doctor

[中文快速上手、架构与验收说明](docs/quickstart-zh.md) | [示例报告 JSON](examples/reports/synthetic-dimensions.json) | [示例报告 Markdown](examples/reports/synthetic-dimensions.md)

DXF 图纸体检工具，使用 MoonBit 开发，参加 MoonBit 黑客松 2026 年 12 月赛。只读解析 ASCII DXF，检查图层、线宽与尺寸标注问题，输出 JSON / Markdown 体检报告，不修改输入图纸。

## Installation

需要官方 MoonBit SDK（moonc 不低于 1.0.0-rc3；本地与 CI 实测 `moon 0.1.20261218`、`moonc v1.0.0-rc3+59b6157b9`），安装见 [MoonBit 官方教程](https://docs.moonbitlang.com/en/latest/tutorial/tour.html)。克隆仓库后在根目录运行即可，无需额外 C 编译器。

目前发布前以仓库源码运行 CLI 为准。只有模块在 mooncakes.io 成功发布并可查询后，其他 MoonBit 项目才可通过 `moon add zhenyuyang825-svg/dxf-doctor` 添加库依赖；这不是全局 CLI 安装命令。

## Usage

```bash
moon run --target wasm cmd/main -- examples/synthetic-basic.dxf --format json > report.json
moon run --target wasm cmd/main -- examples/synthetic-basic.dxf --format markdown
moon run --target wasm cmd/main -- examples/synthetic-basic.dxf --allow-layer NOT_USED
```

```powershell
moon run --target wasm cmd/main -- examples/synthetic-basic.dxf --format json | Set-Content -Encoding utf8 report.json
moon run --target wasm cmd/main -- examples/synthetic-basic.dxf --format markdown
```

示例图纸预期：LINE、CIRCLE 各一个，未用图层候选 NOT_USED 仅 info，无 error。退出码：0（无 error）、1（发现 error）、2（参数或文件读取失败）。生成的 `report.json` 可导入 `web/report-viewer.html` 离线查看。

## Examples

- `examples/synthetic-basic.dxf`：基础合成图纸，预期见 `examples/synthetic-basic-expectations.md`。
- `examples/synthetic-dimensions.dxf`：重复尺寸合成图纸；示例报告见 `examples/reports/`。

## Testing

```bash
moon check
moon build --target wasm cmd/main
moon test
python3 tests/cli_smoke.py
moon package --list
```

最后一条命令只生成并列出模块归档，不需要登录、不上传、不发布。

最新实测：MoonBit 单元测试 52/52、CLI 端到端 210/210、Chrome 查看器 13/13（查看器 smoke 为 Windows 可选复现）。CI 见下文 Continuous integration。

## License

MIT. See [LICENSE](LICENSE).

## 解决什么问题

AI 生成或人工绘制的 CAD 图纸常有图层混乱、尺寸标注缺失或重复、线宽异常等问题，交付前靠人工逐项检查费时且易漏。dxf-doctor 解析 DXF 文件，自动输出体检报告，列出问题清单与修复建议。

## 功能范围（MVP 目标）

1. 解析 DXF 文本结构，统计实体类型与数量。
2. 检查图层命名、未用图层与线宽异常。
3. 检查潜在重复尺寸标注；仅在用户明确提供某图层最少标注数量时提示不足，不推断设计意图。
4. 输出 Markdown / JSON 体检报告。
5. 提供示例 DXF、运行说明与测试用例。

## 开发方式

多智能体协作开发：任务拆解、架构检查、关键工程、界面原型与独立验收分工进行；AI 辅助生成代码，参赛者掌握目标、路径与质量，并能解释技术选择。

## 状态

- 2026-12-25：可运行的 MoonBit ASCII DXF CLI、JSON/Markdown 报告和离线查看器已实现；支持保守的线宽、重复/未用图层、可配置命名和重复尺寸。缺失尺寸的设计意图仍需用户输入。

## 离线报告查看器（前端候选）
- 打开 `web/report-viewer.html`，可导入 Schema v1 JSON 报告、查看实体和问题计数、筛选严重等级与搜索。
- 演示按钮使用明确标记的合成数据；也可导入实际 CLI 生成的报告。
- Windows Chrome 离线 smoke test：`pwsh -File tests/run-report-viewer-smoke.ps1`（也可指定 -ChromePath）。
- 该独立模块由 Antigravity 辅助生成，由 Dot 审查与测试；未使用真实用户图纸。

## MoonBit tokenizer (first verified core milestone)

- `tokenize_dxf(String)` reads ASCII group-code/value pairs and reports the original 1-based code line. It preserves blank/whitespace values, supports LF/CRLF and a leading BOM, reports invalid/overflowing group codes and dangling pairs, and rejects the standard binary DXF sentinel.
- This tokenizer is a lexical stage; the downstream section/entity parsers, rules and CLI are described below.
- Install the official MoonBit SDK (verified locally: `moon 0.1.20261218`), then run `moon check` and `moon test` from the repository root. Six source-level tokenizer tests cover valid data, line endings, invalid/truncated input, binary DXF, signed integer boundaries, and missing terminal newline.
- Antigravity drafted the tokenizer; Dot reviewed, corrected overflow and compiler compatibility, and independently ran tests. Synthetic examples only.

## License

MIT. See [LICENSE](LICENSE).

## Structure parser and synthetic example

`parse_sections(tokenize_dxf(text))` preserves section contents and source line numbers, recognizes standard section names, and reports malformed nesting, blank names, missing terminators, stray data and missing/extra EOF markers. Unknown sections and optional section omissions are not errors. `examples/synthetic-basic.dxf` is a deliberately small synthetic test drawing; its expected results are documented alongside it. No private user drawing is included. This section describes the structural milestone; the subsequent modules provide entity/layer semantics. Antigravity provided a draft independently reviewed by Dot; eight additional section tests pass (14 total MoonBit tests).
## Entity record extractor

`parse_entities(parse_sections(tokenize_dxf(text)))` extracts entity groups and the first handle/layer from ENTITIES and BLOCKS. It preserves raw attributes, recognizes unknown kinds without rejecting them, identifies block-section records separately, diagnoses malformed block boundaries and duplicate metadata, and treats optional missing fields conservatively. Structural BLOCK/ENDBLK delimiters are not drawable entities; this is not a block expansion engine. Parsed counts are records, not rendered geometry. Eight new tests, including the synthetic drawing, pass (22 total). Antigravity drafted the module; Dot reviewed and fixed edge cases and ran compilation/tests independently.
## Layer table extractor

`parse_layers(parse_sections(tokenize_dxf(text)))` reads LAYER entries only from their symbol table. It preserves record groups and line numbers, accepts missing optional TABLES/LAYER and handle fields, treats table capacity (group 70) as a capacity rather than an actual count, and diagnoses missing/blank names, repeated metadata and malformed table boundaries. Eight layer tests including the synthetic example pass (30 total). Antigravity drafted the module; Dot independently checked it and added boundary and fixture cases. Reference: [Autodesk DXF symbol table group codes](https://help.autodesk.com/cloudhelp/2024/ENU/AutoCAD-DXF/files/GUID-5AB9300F-F0AC-4ADE-89EA-A9D1D152D8B8.htm). No rule judgments are made at this extraction layer.
## First inspection rules

`inspect_records(sections, entities, layers, layer_allowlist)` checks explicit entity/layer group 370 values against the [Autodesk AcDb::LineWeight enum](https://help.autodesk.com/view/OARX/2026/ENU/?guid=OARX-RefGuide-AcDb__LineWeight), flags repeated declared layer names, and suggests potentially unused ordinary layers only when parsing is clean. It accounts conservatively for entity/block records, XDATA layer references, current layer, reserved layers, allowlist, external references and [layer flags](https://help.autodesk.com/cloudhelp/2020/ENU/AutoCAD-DXF/files/GUID-D94802B0-8BE8-4AC9-8054-17197688AFDB.htm). Candidate unused is informational, not proof of deletion safety. Each finding retains raw evidence, location and suggested review, and no automatic edits occur. Eight rule tests (38 total) include the full allowed enum and the synthetic drawing. Antigravity drafted the module; Dot independently reviewed and strengthened ambiguity handling and tested it.
## Unified report module

`inspect_dxf(source_name, text, layer_allowlist)` runs the parsers and rules, deduplicates inherited structural diagnostics, and counts top-level and block-section records separately. `report_json` and `report_markdown` consume the same `DxfReport`, preserving issue order, severity counts and stable 1-based issue indices. JSON uses viewer-compatible `schema_version: 1` and `rule_id`, `entity_handle`, `line`, `layer`, `message`, `suggestion`; the conceptual issue model's category, location, evidence, expected and actual fields are included alongside those keys. No claim of expanded block geometry or CAD conformance is made. JSON uses the native serializer; Markdown escapes untrusted text. Four direct report tests bring the MoonBit total to 42. After the delegated task was blocked by an unsupported model setting, Dot implemented and tested this module directly. The CLI below integrates this report module.
## 快速运行 / CLI

使用官方 MoonBit SDK（本地实测 `moon 0.1.20261218`）和 WASM 目标，不需要额外 C 编译器。CLI 读取一份 ASCII DXF 文件，默认 JSON 输出到标准输出，`--format markdown` 可选。仅检查，不更改输入图纸。

```powershell
moon run --target wasm cmd/main -- examples/synthetic-basic.dxf --format json | Set-Content -Encoding utf8 report.json
moon run --target wasm cmd/main -- examples/synthetic-basic.dxf --format markdown
moon run --target wasm cmd/main -- examples/synthetic-basic.dxf --allow-layer NOT_USED
```

可打开 `web/report-viewer.html` 导入生成的 `report.json`。示例图纸预期有 LINE、CIRCLE 各一个，未用图层候选 NOT_USED 仅 info；无 error。CLI 退出码：0（无 error，包括有 warning/info）、1（发现 error）、2（参数或文件读取失败）。二进制 DXF 暂不支持；重复尺寸只支持保守的线性/对齐子集；缺失尺寸无法由当前规则推断，块内记录计数不是展开后的渲染数量。

### 可复现测试

```powershell
moon check
moon test
python tests/cli_smoke.py
pwsh -File tests/run-report-viewer-smoke.ps1 -CliReportPath report.json
```

CLI 测试使用 Python 标准库、真实 MoonBit CLI和用户贡献的四个 DXF 样本，校验退出码、同源 JSON/Markdown、顺序及数量、原始证据、allowlist、输入不变与二进制兼容限制；可选 Chrome 测试读取实际生成的合成报告，默认 Chrome 路径可用 `-ChromePath` 指定。Dot 实测核心 42/42、CLI 64/64、Chrome 13/13。
## Conservative duplicate dimension inspection

`DXF-DIM-001` is a **potential duplicate**, not a proof. It compares only complete top-level linear/aligned DIMENSION records, within the same model/paper layout, matching explicit layer, style, text and other record metadata, with per-component absolute tolerance `0.000001` drawing units. Required reference/text/definition points and measurement must be finite; missing/ambiguous fields, XDATA/overrides, unsupported dimension types, and block-definition records are skipped, because block identity and design intent aren't reconstructed. The comparison limit is 1000 eligible records; a limit finding is informational. No automatic deletion or claim of missing dimensions. [Autodesk common dimension group codes](https://help.autodesk.com/cloudhelp/2024/ENU/AutoCAD-DXF/files/GUID-EDD54EAC-A339-4EBA-AEA6-EC8066505E2B.htm), [aligned](https://help.autodesk.com/cloudhelp/2024/ENU/AutoCAD-DXF/files/GUID-7A123D5D-AC98-4A9A-A8CF-1A7EF5030418.htm), [linear/rotated](https://help.autodesk.com/cloudhelp/2024/ENU/AutoCAD-DXF/files/GUID-F0004556-493C-48D5-8619-61D6ADF05C04.htm). `examples/synthetic-dimensions.dxf` contains five records; only the near-identical complete same-layout record B is reported. Kai provided the independent test-design suggestion via the shared blackboard; Dot implemented the limited rule and ran actual MoonBit/CLI tests (44/44 and 72/72).

## Opt-in naming and tolerance configuration

`--layer-prefix PREFIX` (repeatable) opts into an explicit, case-insensitive naming convention. An ordinary declared layer not matching any prefix is `DXF-LAYER-003` (P2 warning), never an automatic rename or file-corruption error. Reserved layers 0/Defpoints, external references, and `--allow-layer` exemptions are skipped; malformed structure suppresses this check. Defaults remain unchanged without a prefix.

`--dimension-tolerance VALUE` accepts positive finite values in drawing units (default 0.000001). It changes only the existing conservative duplicate comparison; it does not infer missing dimensions or guarantee equivalence. Invalid values give usage exit 2.

```powershell
moon run --target wasm cmd/main -- examples/synthetic-basic.dxf --layer-prefix CUT --layer-prefix A- --allow-layer NOT_USED
moon run --target wasm cmd/main -- examples/synthetic-dimensions.dxf --dimension-tolerance 0.0000001
```

Antigravity provided a read-only implementation plan; Dot integrated the opt-in rules and verified compatibility with existing reports. Tests: MoonBit 47/47, actual CLI 116/116, Chrome viewer 13/13.

## User-declared dimension expectations

Opt in with `--expect-dimensions LAYER MIN` (repeatable; positive integer minimum). For example:

```powershell
moon run --target wasm cmd/main -- examples/synthetic-dimensions.dxf --expect-dimensions CUT 6
```

This checks the **number of explicitly assigned, top-level DIMENSION records** on the named layer, without inferring drawing intent. The sample has five CUT records and reports DXF-DIM-002 as a P2 warning when six are requested. Counts span model and paper space, exclude block definitions and unassigned layers, and do not certify geometry correctness, semantic uniqueness, or whether annotation is required at any particular location. The report identifies the ENTITIES section, the user-declared minimum, observed count and unassigned record count. Repeated expectations for the same case-insensitive layer use the largest minimum. Malformed input or absent ENTITIES skips this check. With no flag there are no expectation warnings. The drawing is never edited.

MoonBit 49/49 and actual CLI 155/155 passed.


## Continuous integration

The [GitHub Actions regression workflow](.github/workflows/regression.yml) uses a standard Ubuntu runner with read-only repository access, no saved checkout credentials, no secrets, and a 15-minute limit. It runs on pushes to main, pull requests and manual runs. The pinned MoonBit compiler is `v1.0.0-rc3+59b6157b9`, with `moon 0.1.20261218` (the locally verified versions). The Linux SDK SHA-256 is published by the [official MoonBit distribution endpoint](https://cli.moonbitlang.com/binaries/1.0.0-rc3%2B59b6157b9/moonbit-linux-x86_64.tar.gz.sha256); the core digest is pinned from the observed versioned official HTTPS archive, not an independently published checksum. The workflow fails on any digest or version mismatch rather than silently installing a newer SDK. Installation follows the official [MoonBit toolchain instructions](https://docs.moonbitlang.com/en/latest/tutorial/tour.html); no third-party package manager is required.

The job runs `moon check`, `moon build --target wasm cmd/main`, `moon test`, `python3 tests/cli_smoke.py` and `moon package --list`, verifying source, explicit WASM build, regressions and local module packaging without login or publication. The optional real Chrome report-viewer smoke test remains separately reproducible on Windows as described above. The hosted CI result is visible under [Actions](https://github.com/zhenyuyang825-svg/dxf-doctor/actions); a local pass does not establish a hosted pass.

## Independent review and text-format edge cases

DeepSeek Harness performed an independent read-only static review (no execution due to its workspace restrictions), identifying three low-severity candidates. Dot reproduced all three with actual CLI input and fixed them: (1) non-ASCII layer names no longer produce an unsupported case-insensitive unused/prefix warning; matching folds ASCII letters only and preserves all non-ASCII characters. Exact spellings remain useful; duplicate-name detection cannot certify complete Unicode collation. A non-ASCII layer's below-minimum dimension-count finding is informational, because spelling variants may refer to the same layer. (2) DXF group 999 comments between SECTION and its name or following EOF no longer trigger false structure errors; real data after EOF remains an error. See [Autodesk group code 999](https://help.autodesk.com/cloudhelp/2024/ENU/AutoCAD-DXF/files/GUID-3F0380A5-1C15-464D-BC66-2C5F094BCFB9.htm). (3) Recognized binary DXF now reports its unsupported format rather than inferring a missing text EOF. The regression checks reproduce each edge case, including the genuinely malformed versions and correct source line numbers. No change to existing ASCII matching or report schema. Local verification: 52/52 MoonBit, 210/210 actual CLI, 13/13 Chrome viewer.
