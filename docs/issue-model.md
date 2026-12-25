# Issue 数据模型

每条体检问题固定包含以下字段，JSON 与 Markdown 报告同源生成，保证计数一致。

| 字段 | 类型 | 说明 |
|---|---|---|
| ruleId | string | 规则编号，如 DXF-P0-001 |
| severity | enum | error / warning / info |
| category | enum | P0 结构 / P1 证据 / P2 合规 |
| location | object | line（行号）、section（段名） |
| entityHandle | string? | 实体 handle，无则为 null |
| evidence | object | groupCode（原始组码）、rawValue（原始值） |
| expected | string | 期望值或期望状态 |
| actual | string | 实际值或实际状态 |
| suggestion | string | 修复建议 |

## 规则取舍

- 未知扩展与厂商 XDATA 默认只报 info，不误判为错误。
- 阈值可配置；allowlist 可按 ruleId、entityHandle、图层限定。
- 启发式判断标注为 P2 合规，不冒充规范结论。

## 测试样本

- `tests/fixtures/valid-minimal.dxf`：最小合法文件，应零 error。
- `tests/fixtures/truncated.dxf`：截断文件，应报结构错误且不崩溃。
- `tests/fixtures/missing-eof.dxf`：缺失 EOF，应报结构错误。
- `tests/fixtures/odd-lines.dxf`：奇数行，组码/值不成对，应报定位错误。
