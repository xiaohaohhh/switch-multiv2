# MultiAgent V2 兼容拓展

这是一个独立的 Codex++ 拓展，作用于 **Codex++ 本地网关模式**：

`Codex Desktop -> Codex++ 本地网关 -> MultiAgent V2 兼容拓展 -> Codex++ 上游模型`

官方直连模式不经过 Codex++ 网关，因此本拓展不会生效，也不会改写直连请求。

## 功能

- `gateway.request`：对请求体做安全的递归副本，保留字段、顺序、`null`、空数组和未知字段；不硬编码模型、供应商、Key 或端口。
- `gateway.response`：保留 Responses SSE 事件，并对常见的 `agent_message`、`encrypted_content`、`encrypted_function_args` 在事件顶层和 `item` 层之间做行为兼容补全。
- 识别 `spawn_agent` 与 `send_message` collaboration function call，但不执行、不改写其参数内容。
- 中间件异常、不可识别事件和禁用状态均自动原样放行；调试日志默认关闭，开启时只记录事件类型或“检测到 MultiAgent 请求”，不输出正文、Token、Key 或加密值。

## 安装与启停

在 Codex++ 管理器的「万物皆拓展 -> 本地」中安装此拓展目录或打包文件，启用后热重载。设置中的「启用兼容处理」可在不卸载拓展的情况下停用逻辑；「调试日志」默认关闭。

拓展只挂载 `gateway.request` 与 `gateway.response`，不声明 provider、route 或端口，也不接管 Codex++ 直连链路。

## 来源与许可证

协议字段和事件名称依据以下项目的公开文档与测试行为进行**独立重实现**，没有复制其源代码：

- codex-mixin: https://github.com/Edward-lyz/codex-mixin（项目声明 CC BY-NC 4.0）
- Codex++: https://github.com/BigPizzaV3/CodexPlusPlus（项目声明 AGPLv3）

本拓展代码采用 MIT。由于未复制 CC BY-NC 4.0 或 AGPLv3 代码，仅记录行为来源；若未来直接移植代码，需重新进行许可证兼容审查。

## 测试

```text
node --test tests/protocol.test.mjs
```

测试覆盖普通请求原样通过、嵌套 collaboration/encrypted 字段、未知字段保留、重复/终端事件、`null` 和空数组边界。

## 已知限制

- Codex++ 网关 API 提供的是已解析的 Responses 事件迭代器；本拓展不重新实现 SSE framing、重排或重试。
- 若上游使用尚未观测到的 MultiAgent V2 字段布局，本拓展会保留原字段并原样放行，但不会猜测其语义。
- `agent_message` 的增量聚合依赖上游已经按 Responses 事件发送；本拓展不会合成缺失的 delta。
