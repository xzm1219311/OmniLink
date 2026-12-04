# OmniLink 自动测速链修复报告（供 Muse 云端复核）

- 日期：2026-12-04
- 仓库：`xzm1219311/OmniLink`
- 分支：`main`
- 本次代码基线（报告提交前）：`6c3fa405fe207cb66c57ad7acb1dffee4a8feee0`
- 原审查基线：`b53650dd66eb2a85279dfaf94f337736be09364f`
- 核心版本：sing-box / libbox 1.14.7
- 当前状态：源码修改已提交；GitHub Actions 会在本报告和代码提交后自动运行；**请以仓库 Actions 页面最新一条 Android CI 的最终结论为准**。本报告撰写时尚未获得最终 CI 结论；没有进行 Android 真机数据面验收。
- 本报告目的：请 Muse 针对修改后的真实仓库代码和生成配置重新做静态审查、官方 sing-box 1.14.7 配置校验与云端实验设计复核。

## 0. 本次修改原则

保留产品核心设计：**每一跳仍然是候选节点池，每一跳仍由 sing-box `urltest` 自动选取，后续跳仍通过前一跳的自动组作为 `detour`。**

本次不把链路改成固定节点，不删减每跳候选池，也不把“延迟最优”包装成“带宽最优”。本次重点修复 DNS bootstrap、测速切换稳定性、端点级重复节点风险和 VMess alterId 解析。

## 1. 变更摘要

| Muse 原问题 | 修改状态 | 代码位置 |
|---|---|---|
| P1 两层 urltest 同频耦合、容差过小 | 已修改默认参数与逐跳间隔 | `ProxyChainProfile.kt`、`ProxyChainProfileValidator.kt`、`SingBoxChainConfigBuilder.kt` |
| P2 切换时中断所有已有连接 | 默认改为 false | `ProxyChainProfile.kt`、`SingBoxChainConfigBuilder.kt` |
| P3 节点域名可能经链解析形成 bootstrap 环路 | 每个链路候选 outbound 指定 `domain_resolver: dns-direct` | `SingBoxChainConfigBuilder.kt` |
| P8 同一物理节点不同 ID 重复入链 | 构建时按端点身份拒绝重复 | `SingBoxChainConfigBuilder.kt` |
| P9 alterId 字符串/异常值处理 | 严格整数解析；非法值报告导入错误；sing-box JSON 也读取 `alter_id` | `SubscriptionParser.kt`、`NodeUriParser.kt` |

## 2. 详细修改

### 2.1 P1：降低逐跳测速耦合和切换振荡

原行为：
- 每跳使用同一个 `interval`，默认 3 分钟；
- 每跳使用同一个 `tolerance`，默认 50ms；
- 第二跳探测流量经过第一跳当前选中的节点，第一跳切换后第二跳的延迟环境随之变化。

修改后：
- 第一跳默认间隔：`3m`；
- 第二跳默认间隔：`5m`；
- 第三至第五跳默认间隔：`10m`；
- 新增 `laterHopInterval` 字段，默认 `5m`，允许配置第二跳间隔；
- 默认切换容差从 `50ms` 提高到 `200ms`；
- 校验器将容差范围收紧为 `100..1000ms`，拒绝 0、50 等容易追逐细小抖动的设置。

实际生成策略：
- 第 1 跳使用 `profile.interval`；
- 第 2 跳使用 `profile.laterHopInterval`；
- 第 3–5 跳使用 `10m`。

请 Muse 重点核验：sing-box 1.14.7 的 urltest 是否接受上述 interval 字符串；多层 urltest 的探测调度是否按各组独立间隔执行；此策略是否能降低相互追逐，而不是造成后续跳故障恢复过慢。请不要仅凭参数推断稳定性，应说明可能的边界情况。

### 2.2 P2：默认不主动断开已有连接

原默认值：`interruptExistingConnections = true`。

修改后：
- 默认值改为 `false`；
- 构建器仍将该值明确写入每个 urltest 组的 `interrupt_exist_connections`；
- 用户显式设置 true 时仍可启用中断行为。

预期：urltest 改选候选时，不主动要求中断已有连接，尽量让现有会话继续使用旧出站；新连接使用新选择。该设置不保证所有协议、所有切换场景下的连接都能无缝迁移。

请 Muse 验证配置字段在 1.14.7 中的语义，并明确“保留现有连接”与“把已有 TCP 会话迁移到新节点”不是一回事。也请检查多跳情况下切换前一跳导致下游旧连接是否仍可能自然失败。

### 2.3 P3：节点服务器域名通过直连 DNS bootstrap

修改位置：`SingBoxChainConfigBuilder.kt`。

每个链路候选 outbound 构建成功后，增加：

```json
{
  "domain_resolver": "dns-direct"
}
```

`dns-direct` 已在 `SingBoxDnsBuilder` 中定义为 UDP DNS `223.5.5.5:53`。该设置不依赖链尾 urltest 组，避免“先解析节点服务器域名才能拨号，但 DNS 又要先穿过这条链”的依赖环。

注意：
- 这是针对链式配置中所有候选 outbound 的设置，不依赖静态收集域名列表；
- 当前单节点配置构建路径没有在本次改动中统一增加该字段；
- 直连 DNS 的可达性、运营商 DNS 劫持、隐私影响和中国大陆网络环境表现仍需云端与真机验证；
- 请 Muse 核实 `domain_resolver` 字符串写法和 outbound dial 字段位置是否完全符合 sing-box 1.14.7 schema，尤其在 outbound 同时配置 `detour` 时是否按预期先用 dns-direct 解析服务器地址。

### 2.4 P8：构建阶段端点级重复检测

修改位置：`SingBoxChainConfigBuilder.kt`。

构建器不再只依赖节点 ID 的去重结果，而是在展开每跳候选时，额外计算端点身份键：

- 协议；
- 服务器地址（去除首尾空白、末尾点号并转小写）；
- 端口；
- username；
- password；
- UUID；
- cipher。

同一条链中若身份键重复，无论 ID、节点名称是否不同，均返回 `Unsupported`，错误信息包含重复节点名称和服务器端口。此举防止同一物理节点被伪装成不同候选，尤其避免跨跳重复形成没有实际意义的“伪链”。

边界与待评估点：
- 当前在链路配置构建阶段拒绝重复，不会自动合并或静默删掉节点；
- 当前身份键不包含 TLS SNI、传输路径、Reality 公钥等字段。请 Muse 判断对于“物理节点”判定，这些参数是否应纳入身份键，或当前字段足以识别服务器资源；
- 不同协议/端口/认证信息是否应视为独立服务，请给出建议；
- 订阅导入结果本身尚未做全局端点去重，避免误删同服务器上有意配置的不同服务。

### 2.5 P9：VMess alterId 严格整数解析

修改位置：
- `SubscriptionParser.kt`
- `NodeUriParser.kt`

变更：
- Clash YAML 的 `alterId` / `alter-id` 支持整数或整数字符串（例如 `"16"`）；
- sing-box JSON 的 `alter_id` 也写入统一 Node 模型；
- VMess URI Base64 JSON 的 `aid` 使用严格整数解析；
- 不再用 `toDoubleOrNull()?.toInt()` 接受小数并截断；
- 若字段存在但不是整数或超出 Int 范围，解析会明确失败，并进入订阅导入错误报告，而不是静默变成 null / 0。

请 Muse 检查 VMess 的 alterId 字段在 sing-box 1.14.7 中的类型要求，并评估是否需要对旧式 VMess 配置的其他数值字段使用同样严格策略。

## 3. 新增/更新的回归测试

本次已修改或新增测试：

1. 两跳链断言默认 `interrupt_exist_connections=false`；
2. 两跳链断言候选 outbound 存在 `domain_resolver=dns-direct`；
3. 两跳链断言第一跳 `3m`、第二跳 `5m`；
4. 三跳链断言第三跳 `10m`；
5. 容差校验拒绝负值、0、50ms 和大于 1000ms；
6. 同一协议、服务器、端口、凭据但节点 ID/名称不同，跨跳时拒绝构建；
7. Clash YAML 的字符串 `alterId: "16"` 被解析为整数 16，且生成 sing-box `alter_id: 16`；
8. Clash YAML 的非法 `alterId: "1.5"` 进入错误报告。

请 Muse 检查测试是否覆盖到真实回归风险，并建议还需要补充的配置样本。CI 最终结果将在本报告后续更新。

## 4. 明确未在本轮解决的问题

以下事项保留为后续工作，不应把本轮报告解读成已全部解决：

- P4：某一跳所有候选全死时的 UI 兜底/自动降级，目前没有 selector 并列降级入口或 watchdog；
- P5：urltest 仍主要按 HTTP 探测延迟选优，不代表带宽、丢包、出口 IP 信誉或注册成功率；
- P6：候选数量上限仍为每跳 20，校验器仍保留 30s/1m 选项；本轮仅通过默认逐跳间隔降低探测频率；
- P7：尚未实现“启动后主动等待一轮测速再宣布链路可用”的状态机；不能把核心启动当作链路可用；
- P10：DNS 策略仍是 `prefer_ipv4`，IPv6 DNS 和 IPv6 流量需要单独验收；
- P11：明文 HTTP/SOCKS 节点的风险提示尚未补充；
- 尚未完成真实节点数据面测试、国内网络连通测试、DNS 泄漏测试、节点切换中既有连接保持测试。

## 5. 请 Muse 执行的云端验证任务

请以当前 `main` 分支最新提交为准，不要只验证本报告中的手工示例。

### A. 配置 schema 验证
- 从仓库实际构建器生成 2 跳、3 跳、5 跳配置；
- 每个 hop 至少放 2 个候选，包含域名型服务器和 IP 型服务器；
- 使用官方 sing-box 1.14.7 执行 `sing-box check`；
- 验证 `domain_resolver: dns-direct` 在有/无 detour 的 outbound 中均通过；
- 验证每跳 urltest 的 interval、tolerance、interrupt 字段。

### B. 多跳拓扑与 DNS bootstrap
- 画出每个候选 outbound 的 detour 关系；
- 检查是否存在循环 detour、悬空 tag 或错误的链尾；
- 证明域名型节点的解析请求走 dns-direct，而不是 dns-remote / 链尾组；
- 检查测速 URL 域名仍走 dns-direct；
- 评估 DNS direct 不可用时是否会全链不可用，并给出最小安全回退建议。

### C. urltest 稳定性语义
- 说明各 hop interval 是否真正独立调度；
- 检查 tolerance 200ms 是否符合 1.14.7 的单位和语义；
- 检查 `interrupt_exist_connections=false` 在前跳和后跳变化时对已有 TCP/UDP 流的真实效果；
- 若可用真实节点，请做受控的切换试验；若环境无法出网，请明确标记未验证，不要用 check 通过替代数据面结论。

### D. 端点级去重
- 测试同一端点不同 ID、主机名大小写差异、末尾点号差异、凭据相同；
- 测试同服务器不同端口、不同协议、不同凭据；
- 评估是否应纳入 SNI/Reality key/transport 参数；
- 检查错误信息是否能帮助用户找到重复节点。

### E. alterId 解析
- 测试 YAML 整数、YAML 字符串整数、sing-box JSON 整数、VMess URI 字符串整数；
- 测试小数、空字符串、负值、超 Int 范围、字段缺失；
- 核实错误会进入导入报告且不会静默转成 0。

## 6. 交付给修改者的反馈格式

请按以下结构返回，便于下一轮直接修复：

1. **验证结论**：通过 / 部分通过 / 不通过；
2. **可复现问题**：文件位置、最小配置、命令、实际报错；
3. **schema 意见**：严格对照 sing-box 1.14.7，而不是其他版本；
4. **设计意见**：哪些参数需要调整，哪些建议不应采纳及原因；
5. **新增测试**：提供可自动化的最小样例；
6. **数据面状态**：真实节点是否可连；若测试网络出口受限，明确说明限制；
7. **最终建议**：允许进入 Android 真机验收，或必须先修复后再验收。

**重要：本轮不要求 Muse 证明国内网络能用。** 云端只负责确认配置结构、核心行为边界和可复现技术问题；国内网络表现留待用户在 Android 真机上测试。

## 7. 当前提交与验收状态

- 核心代码及测试逐文件提交至 `main`；
- 最新代码提交（本报告提交前）：`6c3fa405fe207cb66c57ad7acb1dffee4a8feee0`；
- 对应 GitHub Actions：请打开仓库 Actions 页面，选择最新的 Android CI run（文档提交会触发新的 CI，因此旧 run 可能被并发策略取消）；
- CI 在撰写本报告时处于 queued / in progress，最终状态需以 GitHub Actions 页面为准；
- 目前没有声称 sing-box check 已通过，也没有声称 APK 已重新构建或真机测试通过。

建议验证入口：
- GitHub Actions（最新运行）：`https://github.com/xzm1219311/OmniLink/actions`
- 代码仓库：`https://github.com/xzm1219311/OmniLink`

---
本报告是待独立验证的实现说明，不代替 Muse 的实际验证记录。若 Muse 的结果与本文预期不同，以可复现的官方 1.14.7 验证结果为准。
