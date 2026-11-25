# artcraft-office 上游反馈清单

> 整理自 dsh-craft-office（DSH 侧边栏集成方）的完整接入过程，供向 craft-office 项目反馈。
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

> ✅ **部分采纳（2026-11-24 包）**：已原生支持 `ARTCRAFT_ALLOW_HOSTS` 环境变量追加白名单
> （逗号/空格/分号分隔，paths 默认 `/*`，与 config.toml 合并生效）。下游 server.mjs 已同步兼容该变量名。
> 仍开放：allow_hosts 匹配语义文档化；「数据源即白名单」原生模式。

- **现象**：`doc.allow_hosts` 是唯一的代理白名单入口；config.toml 不入库，且语义靠猜——
  host 匹配按主机名（端口全放行，`allow_ports = []` 时）、paths 支持 `*` 前缀等，均需实测验证。
- **建议**：
  1. 文档化 allow_hosts 的完整匹配语义（scheme / host / port / path）；
  2. 支持环境变量追加白名单（下游已自造 `YCCRAFT_ALLOW_HOSTS`，上游若原生支持可对齐）；
  3. 下游实际做法：直接以「资源清单数据源（resources.json）里出现过的域名」生成白名单，
     零配置即安全——上游可以考虑原生支持这种「数据源即白名单」模式。

### P2-1 默认监听 0.0.0.0

> ✅ **已采纳（2026-11-24 包）**：`config.toml.example` 默认改为 `bind = "127.0.0.1:7778"`，
> 并附风险说明注释。与下游 Node 版行为对齐。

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

## 五、2026-11-25 新增反馈（第二轮集成：大文档加载优化与工程卫生）

### N1 大文档加载建议改真流式（最有价值）

> ✅ **部分采纳（2026-11-25 包）**：已实现 fetch streaming，加载遮罩实时显示
> 「已下载/总大小/百分比/耗时」，消除假死观感（`frontend/src/api/doc.ts` fetchBinary）。
> 仍开放：完整档按需分片读 ZIP（`file.open` 接口只收完整字节，需内核宿主桥配合，暂缓）。

- **现象**：前端目前对 `/api/doc/proxy` 整包 GET、全部下载完才开始渲染，34MB docx 在
  限速上游（实测直连 ~293KB/s）下要等 2 分钟，用户观感是「假死」。
- **已验证的基础**：上游存储（TOS 兼容 S3）实测支持 `Range` 请求（`bytes=0-99` 正常回 206 + Content-Range）。
  下游代理已支持 Range 透传/回盘（206 不落缓存），上游前端改造即可用，代理层零改动。
- **建议分两档**：
  1. 最低档（工作量小）：fetch streaming + `Content-Length` 显示「已下载/总大小/耗时」进度条，消除假死观感；
  2. 完整档：按需分片读 ZIP——先取末尾中央目录 + 首页 `document.xml` 渲染第一页，滚动再拉 `media/*`
     （OOXML 的 ZIP 结构天然支持尾部分片）。

### N2 静态资源无缓存策略

> ✅ **已采纳（2026-11-25 包）**：后端三级 Cache-Control——`assets/*`（hash 命名）
> `public, max-age=31536000, immutable`；`fonts/*`、`samples/*` `public, max-age=604800`；
> 其余（html 入口、内核产物）`no-cache`；API 响应不加缓存头。与下游分级对齐。

- **现象**：静态产物（wasm/JS/CSS）响应无 `Cache-Control`，每次打开 Tab 全量重拉 wasm bundle
  （含编译时间），二次打开没有缓存收益。
- **建议**：hash 命名的 `assets/*` 发 `public, max-age=31536000, immutable`；入口 html 发
  `no-cache`（每次回源校验，保证拿到最新 hash 引用）；其余（fonts/samples）发中等时长缓存。
  下游 Node 版已按此三级策略实现，可供参考对齐。

### N3 发版包内旧 hash bundle 未清理

> ✅ **已采纳（2026-11-25 包）**：publish 脚本前端构建前清理 `static/assets` 全量旧产物
> （publish.ps1 / publish.sh），包内只保留 index.html 实际引用的最新一组 hash。

- **现象**：`static/assets/` 里积了十几代历史 `index-*.js/css`（index.html 只引用最新一组 hash），
  包体浪费且误导集成方——下游曾用「文件大小 diff」验证新包，被等长 hash 名 + 相同体积骗过一次。
- **建议**：构建/发版脚本清理非当前引用的 hash 产物，或提供 `--clean` 构建。

### N4 补充 P1-1：`artcraft:save` 的 bytes 载荷与错误路径需明确

> ✅ **已采纳（2026-11-25 包）**：语义已写入 docs/EMBEDDING.md §1.2「保存语义」：
> bytes 恒为完整文档二进制；artcraft:save 仅在保存成功后发出，失败仅内核界面提示，
> 下游收到 save 即可放心落盘。

- **补充**：P1-1 已提事件文档化，这里补两个逆向后仍不确定的点，建议文档明确：
  1. `bytes` 是否始终为完整文档二进制（ArrayBuffer）？编辑大文档时是否可能是增量/引用？
  2. 保存失败（磁盘满/转换失败）时前端行为——是否仍发 `artcraft:save`？有无失败事件？
     下游保存回调目前「收到 save 就执行」，无法感知上游保存失败。

### N5 补充 P0-1：请求 convert-svc 协议文档

> ✅ **已采纳（2026-11-25 包）**：协议已写入 docs/EMBEDDING.md §7（生命周期 PORT= 行 /
> stdin 保活、POST /convert 契约、支持矩阵、跨平台自建步骤）。另：上游本地 svc.js 曾
> 意外丢失（vendor 不入库的代价），已按 convert.rs 协议原样重建并实测 doc→docx 转换通过，
> 该文件自此纳入 git 跟踪。

- **补充**：P0-1 建议将 convert-svc 抽成独立跨平台服务；在此之前，若能提供其 HTTP 协议文档
  （请求格式、转换状态轮询、错误码），下游 Node 版可以自行对接/代理转换服务，
  不必等上游出跨平台构建。

### N6 分版默认端口与 `public_base_url` 示例口径不一致

> ✅ **已采纳（2026-11-25 包）**：publish 脚本统一替换示例内全部 `7778`（`bind` /
> `public_base_url` / 注释示例），三版各自口径一致；docs/EMBEDDING.md §6 新增端口口径表
> （pure 7777 / full 7778 / dsh 7779）、覆盖方式（`ARTCRAFT_BIND` > config.toml）与
> 下游 Node 版固定 7778 的对接说明。

- **现象**：2026-11-25 包的 `config.toml.example` 中 `bind` 已从 `127.0.0.1:7778` 改为
  `127.0.0.1:7779`，但同文件 `public_base_url` 仍为 `http://127.0.0.1:7778`，注释里的示例
  （「确需对外时改绑 0.0.0.0:7778」）也未同步，上游自身口径不一致。
- **影响**：下游集成方（插件）探活与入口链接此前均按 7778 生成；exe 与 Node 版默认端口
  出现分叉后，混用两条链路时会出现「探活 7778 失败 → 误判未运行 → 又拉起 Node 服务」
  的行为，排查时容易混淆。下游插件标准链路为 Node server.mjs（仍绑 7778），不受影响，
  但需要文档明确端口口径。
