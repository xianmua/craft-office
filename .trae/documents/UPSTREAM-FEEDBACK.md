# artcraft-office 上游反馈清单

> 整理自 yc-craft-office（DSH 侧边栏集成方）的完整接入过程，供向 craft-office 项目反馈。
> 目标：把「逆向 bundle + 复刻服务端」才能集成的现状，变成「按文档对接」。

## 一、阻塞集成的问题（按优先级）

### P0-1 服务端只有 Windows 产物

- **现象**：`artcraft-office.exe` 与 `vendor/convert-svc/node.exe` 均为 Windows 二进制，Linux/macOS 无法运行。
- **下游现状**：用 Node 复刻了静态托管 + 文档白名单代理（约 200 行，零依赖）；旧格式
  doc/xls/ppt 转换无法复刻，只能对这类文件提示「格式不受支持」。
- **建议**（任选其一即可解决）：
  1. 服务端（Rust）开源或提供 Linux/macOS 官方构建（Rust 交叉编译成本不高）；
  2. convert-svc 抽成独立跨平台转换服务（或提供 Docker 镜像）；
  3. 至少把转换能力做成可选模块，没有它时 docx/xlsx/pptx/pdf 不受影响（当前行为已如此，确认并文档化即可）。

### P0-2 前端构建 base 固定为根路径

- **现象**：index.html 与 wasm glue 全部使用绝对路径（`/assets/...`、`/fonts/...`），应用只能挂在域名根路径下。
- **下游现状**：宿主侧路由注册只支持精确路径、不支持前缀，且根路径 `/assets` 会与宿主自身资源冲突，
  迫使集成方**必须**为前端单独起一个本地服务，无法复用宿主进程。
- **建议**：vite 构建支持 base 可配（环境变量注入即可），或资源引用改相对路径。
  这样集成方可以把应用挂到任意子路径（如 `/office-app/`），省掉整个独立服务。

### P1-1 嵌入协议无正式文档

- **现象**：`/office?url=<doc>&parentOrigin=<origin>` 入口与 postMessage 事件
  （`artcraft:ready / artcraft:dirty / artcraft:save`）只存在于 `static/host-test.html` 验证页；
  save 事件字段（`name / bytes / saveAs`）与 parentOrigin 校验规则靠逆向前端 bundle 确认。
- **建议**：出一份正式的「第三方嵌入协议」文档：入口参数表、parentOrigin 校验行为、
  事件清单与字段定义、加载失败时的事件表现。
- **附带建议**：`artcraft:save` 增加来源标识（打开文档时的 url 或会话 id）。
  多文档/多 Tab 场景下，下游目前无法区分保存的是哪个文件，只能按 name 猜。

### P1-2 doc/meta、doc/proxy 响应结构未文档化

- **现象**：`/api/doc/meta` 返回 `{ supported, ext, converted }`（下游前端只读这三个字段）、
  错误响应统一 `{ message }`（前端 `$u()` 只读 message）——均为逆向 bundle 得出，无任何文档承诺。
- **建议**：文档化两个端点的请求参数、响应结构、错误码与 `message` 约定，并作为兼容性承诺发布。

### P1-3 代理白名单只能改 config.toml 文件

- **现象**：`doc.allow_hosts` 是唯一的代理白名单入口；config.toml 不入库，且语义靠猜——
  host 匹配按主机名（端口全放行，`allow_ports = []` 时）、paths 支持 `*` 前缀等，均需实测验证。
- **建议**：
  1. 文档化 allow_hosts 的完整匹配语义（scheme / host / port / path）；
  2. 支持环境变量追加白名单（下游已自造 `YCCRAFT_ALLOW_HOSTS`，上游若原生支持可对齐）；
  3. 下游实际做法：直接以「资源清单数据源（resources.json）里出现过的域名」生成白名单，
     零配置即安全——上游可以考虑原生支持这种「数据源即白名单」模式。

### P2-1 默认监听 0.0.0.0

- **现象**：`config.toml.example` 的 `bind = "0.0.0.0:7778"`。内网机器上局域网内任何人都能访问该代理。
- **建议**：默认改 `127.0.0.1`，需要对外时显式改绑并在文档提示风险（代理服务本质是白名单内的转发跳板）。
  下游 Node 版已按 `127.0.0.1` 默认实现。

## 二、验证过、值得保留的设计

- **allow_hosts 白名单代理**：天然防 SSRF，比「代理一切再过滤」安全得多，是正确架构。
- **meta / proxy 两段式**：轻量探测（可 Range 探测）+ 流式转发，职责清晰。
- **流式转发用「空闲读超时」而非总时限**：慢速大文件不被误杀（config.toml.example 注释里写得很清楚，
  建议把这段语义提升到正式文档，下游 Node 版已按同语义实现并实测 34MB/70 秒文件完整回传）。
- **前端 API 调用全部相对当前 origin**（`/api/...`）：换宿主、换端口零改动。
- **postMessage 带 parentOrigin 校验**：嵌入白名单方向正确。

## 三、下游已自行实现的部分（避免上游重复开发 / 便于对齐）

| 能力 | 下游实现 |
| --- | --- |
| Node 版本地服务（静态托管 + meta/proxy + 白名单） | `public/artcraft-office/server.mjs` |
| 服务自动拉起 / 探活 / 随宿主生命周期启停 | 插件 `index.js`（`process.execPath` 拉起，dispose kill） |
| 「资源清单即白名单」+ 环境变量追加 | server.mjs 启动时扫描 resources.json |
| 文档保存事件 → 下游回调（bytes 直接交给宿主） | 插件侧 postMessage 监听 + 可配置 callback |

## 四、集成过程实测记录（供上游回归参考）

- docx（34.4MB）经代理完整回传，头字节 `PK`，耗时 ~70s（慢速上游，空闲超时语义下正常）。
- 带企微附加参数的直链会 `403 SignatureDoesNotMatch`，需先清洗参数只保留 `X-Tos-*` 签名（下游已内置清洗）。
- `/office?url=` 不带 `parentOrigin` 时页面可用，但收不到 save 事件——建议文档明确该参数为「嵌入模式必填」。
- CSS 无外部 url 引用、字体走 `/fonts/` 绝对路径，静态托管覆盖即可。
