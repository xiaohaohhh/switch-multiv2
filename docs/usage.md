# MultiAgent V2 兼容拓展使用说明

本仓库包含一个独立的 Codex++ 拓展，目录为 [`extension/`](../extension/)。

## 适用链路

拓展只在 Codex++ 本地网关模式中生效：

```text
Codex Desktop
  -> Codex++ 本地网关
  -> MultiAgent V2 兼容拓展
  -> Codex++ 上游模型
```

Codex 直连官方或其他上游时不会经过 Codex++ 网关，因此拓展不会执行，也不会改写直连请求。

## 安装

1. 打开 Codex++ 管理器。
2. 进入「万物皆拓展」→「本地」。
3. 选择安装本仓库的 `extension/` 目录，或将该目录打包后安装。
4. 在本地拓展列表中启用「MultiAgent V2 兼容」。
5. 点击热重载；如果管理器显示 `loaded` 且没有错误，安装完成。

Codex++ 会在用户拓展目录中生成自己的 `codexpp.json` 清单。不要手动把 `codexpp.json` 写入仓库源码，避免覆盖 Codex++ 生成的引擎和权限字段。

## 配置

拓展提供两个配置项：

- **启用兼容处理**：默认开启。关闭后请求和响应原样放行，适合排查是否由拓展引起问题。
- **调试日志**：默认关闭。开启后只记录事件类型和是否检测到 MultiAgent 请求，不记录请求正文、Token、API Key、`encrypted_content` 或 `encrypted_function_args`。

拓展没有模型、供应商、端口或 API Key 配置，也不声明自定义 provider、route 或 `gateway.error` 重试逻辑。

## 兼容范围

请求阶段使用 `gateway.request`，保留未知字段、字段顺序、`null` 和空数组，并识别以下 MultiAgent V2 相关内容：

- `spawn_agent`
- `send_message`
- `agent_message`
- `encrypted_content`
- `encrypted_function_args`

响应阶段使用 `gateway.response`，对已解析的 Responses 事件做最小补全，覆盖常见的 `response.output_item.done`、`response.completed`、`response.failed` 和 `response.incomplete`。无法识别的事件、中间件异常和禁用状态均原样放行。

## 如何确认请求经过拓展

1. 确认当前 Codex 使用的是 Codex++ 本地网关，而不是直连模式。
2. 在管理器中确认拓展状态为 `loaded`，并显示 `gateway request: 1`、`gateway response: 1`。
3. 临时打开「调试日志」。
4. 发起一次包含 collaboration 或 MultiAgent V2 字段的请求。
5. 在 Codex++ 日志中确认出现事件类型或 `MultiAgent V2 request detected`。
6. 验证后关闭「调试日志」；默认配置不会输出敏感内容。

## 本地测试

在仓库根目录执行：

```powershell
node --test extension/tests/protocol.test.mjs
```

测试覆盖普通 Responses 请求原样通过、嵌套 collaboration 和加密字段、未知字段保留、重复事件、终端事件、`null` 和空数组。

## 来源与许可证

协议行为参考：

- [codex-mixin](https://github.com/Edward-lyz/codex-mixin)，项目声明 CC BY-NC 4.0。
- [Codex++](https://github.com/BigPizzaV3/CodexPlusPlus)，项目声明 AGPLv3。

本拓展采用 MIT，核心逻辑为行为兼容的独立重实现，没有复制上述项目的源代码。若未来直接移植上游代码，必须重新检查许可证兼容性。

## 已知限制

- Codex++ 网关把上游 SSE 转成已解析事件后才交给拓展；本拓展不重新实现底层 SSE framing、重排、重试或网络连接。
- 对上游尚未观测到的字段布局，拓展会保留并原样放行，但不会猜测其语义。
- 拓展不会合成上游完全缺失的 `agent_message` 增量事件。
