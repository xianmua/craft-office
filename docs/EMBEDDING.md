# 第三方集成指南：iframe 嵌入协议与文档代理 API

> 面向把 ArtCraft Office 嵌入自有系统（如 DSH 插件、工作台页面）的集成方。
> 本文所述结构自 2026-11 起作为兼容性承诺维护；破坏性变更会在 changelog 中标注。

## 1. iframe 嵌入协议

### 1.1 入口

```
http://<host>:<port>/office?url=<文档地址>&parentOrigin=<父页面origin白名单>
```

| 参数 | 必填 | 说明 |
| --- | --- | --- |
| `url` | 是 | 文档地址。支持远端 URL（走白名单代理）与本地样例 `/samples/xxx.docx`（不出网） |
| `parentOrigin` | **嵌入模式必填** | 父页面 origin 白名单，逗号分隔（如 `https://dsh.example.com,https://app.example.com`）。**不带该参数时页面可用，但收不到任何 save 等事件** |

激活条件：页面确实处于 iframe 中（`window.self !== window.top`）且 `parentOrigin` 非空。二者缺一不可；未激活时保存走本地下载，行为与单机使用一致。

安全：中继收发均按 `parentOrigin` 白名单校验 origin，**文档字节不会发给白名单之外的页面**。

### 1.2 事件（iframe → 父页面，`window.postMessage`）

| type | 字段 | 触发时机 |
| --- | --- | --- |
| `artcraft:ready` | `src?` | 内核加载完成、文档即将打开 |
| `artcraft:dirty` | `dirty: boolean`，`src?` | 文档脏状态变化 |
| `artcraft:save` | `name: string`，`saveAs: boolean`，`bytes: ArrayBuffer`，`src?` | 用户在内核内点保存 / Ctrl+S，字节为当前文档完整内容 |
| `artcraft:failed` | `error: string`，`src?` | 打开或加载失败 |

`src` 为打开文档时的 `url` 参数原值，多文档/多 Tab 场景用于区分事件来源；本地样例与直接输入链接打开时同样有值。

保存语义（兼容性承诺）：

- `bytes` **恒为完整文档二进制**（内核保存时全量序列化输出，不会是增量或引用），可直接持久化。
- `artcraft:save` **仅在内核保存成功后发出**；保存失败时失败信息在编辑器界面内提示，不会发出 save 事件，因此下游收到即可放心落盘。
- `artcraft:failed` 承载内核上报的失败信息（典型为文档打开失败）；保存失败目前不产生该事件，依赖界面提示。

### 1.3 指令（父页面 → iframe）

```js
iframe.contentWindow.postMessage(
  { type: 'artcraft:open', name: '报表.xlsx', bytes: arrayBuffer },
  targetOrigin,
)
```

内核未就绪时 `artcraft:open` 会自动排队，就绪后依序打开。

### 1.4 最小接入示例

```js
const iframe = document.createElement('iframe')
iframe.src = 'http://127.0.0.1:7778/office?url=' + encodeURIComponent(docUrl) +
             '&parentOrigin=' + encodeURIComponent(location.origin)
document.body.appendChild(iframe)

window.addEventListener('message', (e) => {
  if (e.origin !== 'http://127.0.0.1:7778') return
  const d = e.data
  if (d?.type === 'artcraft:save') {
    // d.src 区分是哪个文档；d.bytes 可直接持久化（如存入 DSH 文档库）
    persistDocument(d.src ?? d.name, d.bytes)
  }
})
```

### 1.5 保存的三条通路（可并存）

1. **嵌入回调**：如上，字节 postMessage 给父页面（需 `parentOrigin`）。
2. **服务端拉取**：前端把最新字节报到后端内存，第三方服务端持 `SAVE_API_TOKEN` 调 `GET /api/save/latest` 拉取（见 `.env.example`；未配置 token 时该接口自动禁用）。
3. **本地下载**：无嵌入、无 token 时的默认行为，浏览器直接下载文件。

## 2. `GET /api/doc/meta`

请求：`?url=<文档地址>`（与入口同一地址空间；`/samples/` 前缀直接读本地样例目录，不走白名单、不出网）。

响应 `200`：

```json
{ "mime": "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
  "ext": "docx", "size": 1234567, "supported": true, "converted": false }
```

| 字段 | 说明 |
| --- | --- |
| `mime` / `ext` | 「生效形态」的类型与扩展名；旧格式（doc/xls/ppt）在转换引擎可用时上报转换后的 OOXML 扩展名 |
| `size` | 字节数；上游无法探测长度时为 `null` |
| `supported` | 内核能否打开（OOXML 原生支持，或旧格式且转换引擎可用） |
| `converted` | 该文件是否经过旧格式转换 |

## 3. `GET /api/doc/proxy`

请求：`?url=<文档地址>`。校验通过后流式转发上游正文。

- **无总时限**：只有「连接超时 10s + 读空闲超时 `doc.timeout_secs`」——两次读之间无数据才中断，慢速上游传大文件不会被误杀（实测 34MB/70s 慢速链路可完整回传）。
- 上游重定向一律拒绝（防 302 绕过白名单）；建议集成方传入**已签名的直链**，带企微/云厂商附加参数的链接需先清洗到仅保留签名参数。

## 4. 错误响应（meta / proxy 通用）

状态码 + JSON：

```json
{ "code": "invalid_target", "message": "域名不在白名单：example.org" }
```

| code | HTTP | 场景 |
| --- | --- | --- |
| `invalid_target` | 400 | URL 非法 / 协议、端口、域名、路径不在白名单 / 解析到内网 |
| `payload_too_large` | 413 | 超过 `doc.max_bytes` |
| `upstream_error` | 502 | 上游拒绝访问（如签名直链过期）或上游异常 |
| `internal_error` | 500 | 服务端内部错误 |
| `not_configured` | 503 | 依赖的能力未配置（如转换引擎缺失、保存接口未配 token） |

## 5. 白名单与网络防护配置

`config.toml` 的 `[doc]` 节（完整示例见 `config.toml.example`）：

| 配置 | 默认 | 语义 |
| --- | --- | --- |
| `allow_scheme` | `["https"]` | 放行的协议（大小写不敏感）；示例包为联调放开 http |
| `allow_ports` | `[443]` | 放行的端口；**空列表 = 任意端口**（上游仍受 scheme/主机/路径约束） |
| `allow_hosts` | — | 主机白名单。host 精确匹配（大小写不敏感），**唯一通配值是 `*`**（放行任意主机，需自担风险）；不支持 `*.example.com` 形式 |
| `allow_hosts[].paths` | `["/*"]` | 路径白名单。以 `*` 结尾按前缀匹配（`/docs/*` 匹配 `/docs/` 及其后任意路径，不匹配 `/docsx`、`/docs`），无 `*` 为精确匹配 |
| `allow_internal` | `false` | 白名单主机解析到内网/保留网段时是否放行（内网文档服务联调用） |
| `max_bytes` | 50MB | 单文件上限 |
| `timeout_secs` | 30 | meta 探测的总时限；代理转发时为读空闲超时 |

环境变量（部署态免改配置文件）：

| 变量 | 说明 |
| --- | --- |
| `ARTCRAFT_ALLOW_HOSTS` | 追加代理白名单主机，逗号/空格/分号分隔（如 `"a.com b.org"`），paths 默认 `/*`，与 `allow_hosts` 合并生效 |
| `ARTCRAFT_BIND` | 覆盖监听地址（优先级高于 `server.bind`） |

防护层次（按序执行，任一不过即拒绝）：

1. URL 合法性：拒绝带 userinfo（`user:pass@`）的 URL；
2. scheme + port + host + path 白名单；
3. DNS 解析逐 IP 校验内网/保留网段（DENY_NETS：`0.0.0.0/8`、`10/8`、`127/8`、`169.254/16`、`172.16/12`、`192.168/16`、CGNAT、组播/保留段、IPv6 本地段等）；
4. 连接固定到校验通过的解析地址（防 DNS rebinding/TOCTOU）；
5. 上游重定向一律拒绝。

## 6. 服务绑定与端口口径

**默认端口（各发布版不同，打包时写入 `config.toml.example`）**：

| 发布版 | 默认端口 |
| --- | --- |
| 纯净版 pure | `7777` |
| 完全版 full | `7778` |
| DSH 插件版 dsh | `7779` |

同一文件内 `bind`、`public_base_url` 与注释示例口径一致；源码模板默认 `127.0.0.1:7778`（full 口径）。

**覆盖方式**（优先级从高到低）：

1. 环境变量 `ARTCRAFT_BIND`（如 `ARTCRAFT_BIND=0.0.0.0:7778`）；
2. `config.toml` 的 `server.bind` / `server.public_base_url`。

默认只绑本机回环：代理是白名单内的转发跳板，需要局域网/容器外访问时显式改绑并自行评估暴露面。

**与下游集成约定的端口（Node `server.mjs`，固定 `7778`）对接**：下游标准链路是 Node 版服务，固定绑 `7778`；若同机还跑 exe 版，两者端口会冲突或分叉——探活/入口链接生成时务必按实际部署版用上表端口（或 `ARTCRAFT_BIND` 显式指定），不要硬编码 `7778` 去探 exe 版，否则会探到下游 Node 服务或误判未运行又重复拉起。

## 7. 附录：convert-svc 转换 sidecar HTTP 协议

`vendor/convert-svc/` 是可选的旧格式转换服务（doc/xls/ppt → OOXML，基于 `@deepseek-ai/libreoffice-kit`，比 soffice 快约 6 倍）。后端按以下协议自动拉起与管理，**也可脱离本包独立部署/代理**（跨平台自建转换服务时参考）：

生命周期：

1. 后端懒启动：在 `vendor/convert-svc/` 目录下执行 `node svc.js`（stdin 管道、stdout 管道）；
2. 服务就绪后向 **stdout 打印一行 `PORT=<port>`**（后端最多等 30s）；
3. **stdin 关闭（父进程退出）时服务须自行清理并退出**（防孤儿进程）；
4. 转换请求须**串行处理**；请求侧另有 120s 超时。

转换接口：

```
POST http://127.0.0.1:<port>/convert?from=<ext>&to=<ext>
Content-Type: application/octet-stream
Body: 源文件原始字节

200 → 响应体为转换后文件字节（OOXML，ZIP 容器）
非200 → 响应体为错误文本（如文档损坏、格式不支持）
```

支持矩阵（kit 引擎限制）：`doc→docx`、`xls→xlsx`、`ppt→pptx`；**csv 输入不支持**（kit 只能导出 csv 不能读取，返回明确错误提示）。

跨平台自建：Windows 包内自带 `node.exe` 与 `node_modules`；Linux/macOS 需自装 Node 并 `npm install @deepseek-ai/libreoffice-kit`（native 引擎包 `libreoffice-kit-<platform>-<arch>` 可选，缺失时自动回退 wasm 引擎），再将 `svc.js` 拷入目录即可。sidecar 不可用时后端自动回退系统 LibreOffice（`soffice`），两者皆无则旧格式返回「不支持」。
