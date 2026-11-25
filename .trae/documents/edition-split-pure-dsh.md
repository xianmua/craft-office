# 构建分版：纯净版 / DSH插件版 / 完全版

## Context

用户需要三种发布形态：

| 版本 | 内容 | 前端悬浮窗(FanDock) |
|---|---|---|
| 纯净版 pure | 纯 Office 四内核，无 AI、无插件、无 skills/commands | 无 |
| DSH插件版 dsh | 纯净版 + skills/commands。**不含任何引擎插件**（按 DSH 插件格式组织，后续直接部署进 DSH，引擎即 DSH 本身）；plugins 下 ai-assistant、dsh-ai 均不打 | 无 |
| 完全版 full | 现状（悬浮球 + AI 助手 + 插件市场 + 设置面板） | 有 |

探索结论（已核实）：
- 前端 AI 全部运行时拉取（/api/plugins、kernels.json），无编译期依赖；gate 在 `OfficeView.vue:177-182`（shellKernelIds + ai-assistant 启用）。纯净/DSH 版不打 ai-assistant 插件 → AssistantPanel 天然不挂载。
- **唯一硬耦合**：`shellAssistant.ts:532-549 ensureCjkFont` 依赖 kernels.json 的 `cjkFont/cjkFontKeep` 决定是否装中文字体。不打 ai-assistant → 注册表为空 → 中文字体不装 → 全屏方块。必须解耦。
- `shellAssistant.ts:54` 模块加载即 fetch kernels.json，ai-assistant 缺席时 404 报 console.error，需守卫。
- 后端零改动可行：不打 assets 后 `/api/ai/chat` 无 key 自动 503、`/api/plugins` 返回空、`/api/skills` 404；dsh 版保留 skills/commands（`/api/skills`、`/api/assets/file` 可用），供部署进 DSH 后消费。
- `publish.ps1` 无分版机制，且**不构建前端**（要求 backend/static 预部署）→ 需新增按版构建前端步骤，保证包内 static 与 edition 一致。
- 入口页产品坞（OfficeView.vue:30-41）展示插件市场全集：非完全版统一隐藏（pure/dsh 版市场本应为空，隐藏属双保险）。

## 改动方案

### 1. 新建 `frontend/src/artcraft/edition.ts`（约 10 行）

```ts
/** 发布分版：full=完全版（悬浮窗+AI+插件）；pure=纯净版（纯Office）；dsh=DSH插件版（无悬浮窗，保留后端AI能力供外部DSH客户端） */
export const EDITION = (import.meta.env.VITE_EDITION ?? 'full') as 'full' | 'pure' | 'dsh'
/** 完全版专属 UI（悬浮窗/助手/设置/产品坞）是否可用 */
export const AI_UI_ENABLED = EDITION === 'full'
```

Vite 原生透传 `VITE_` 前缀环境变量，vite.config.ts 无需改动；构建时 `$env:VITE_EDITION='pure'` 即生效。

### 2. `frontend/src/views/OfficeView.vue`（4 处小改）

- import `AI_UI_ENABLED` from edition.ts。
- FanDock（L73）：`v-if="AI_UI_ENABLED && !assistantOpen && !settingsOpen"`。
- AssistantPanel（L80）：gate 追加 `AI_UI_ENABLED &&`（在 shellAssistant computed 中加，一处覆盖）。
- SettingsPanel（L88）：`v-if="AI_UI_ENABLED"`（非完全版配置全走 .env，无 UI 入口）。
- 入口页产品坞（L30）：`v-if="AI_UI_ENABLED && dock.length"`。

保存不受影响：内核自身菜单/Ctrl+S 走宿主桥 `@save` 事件，不依赖 dock。

### 3. `frontend/src/artcraft/shellAssistant.ts`（2 处）

- 新增内核 CJK 静态表（值从 kernels.json 固化，四个内核稳定不常变）：
  ```ts
  /** 内核 CJK 字体需求（静态固化，与 ai-assistant 插件解耦：纯净/DSH 版无该插件时字体安装仍生效） */
  const KERNEL_CJK: Record<string, { cjkFont: boolean; cjkFontKeep?: boolean }> = {
    wordcraft: { cjkFont: true, cjkFontKeep: true },
    gridcraft: { cjkFont: false },
    deckcraft: { cjkFont: true },
    pdfcraft: { cjkFont: false },
  }
  ```
- `ensureCjkFont`（L532-536）改从 `kernelDesc(...)?.cjkFont ?? KERNEL_CJK[kernel]?.cjkFont` 取值（cjkFontKeep 同理），AI 在时仍以注册表优先。
- 模块加载级 kernels.json fetch（L54）加 `if (AI_UI_ENABLED)` 守卫，非完全版不发无效请求、无 console 噪音。

### 4. `scripts/publish.ps1` 增加 `-Edition` 参数

- `param` 增加 `[ValidateSet('full','pure','dsh')][string]$Edition = 'full'`（注意保持脚本纯 ASCII 注释，PS 5.1 无 BOM 中文会炸）。
- 新增前端构建步骤（`-SkipBuild` 时跳过，与 cargo 同开关）：`$env:VITE_EDITION=$Edition; Push-Location frontend; npm run build`——保证 static 产物与 edition 匹配（emptyOutDir=false 不动内核 wasm 目录）。
- assets 分版拷贝替换 L34 `Copy-Item assets`：
  - full：现状整目录拷贝。
  - dsh：`robocopy assets → /E /XD ai-assistant dsh-ai`（plugins 清空，保留 skills/commands）。
  - pure：不拷 assets（打印 SKIPPED 提示）。
- zip 名带版本：`artcraft-office-{edition}-{yyyyMMdd-HHmm}.zip`。
- 其余（static/samples/convert-svc/.env.example/config.toml.example）三版相同。config.toml.example 的 `dev_dir` 指向不存在的目录时后端扫描为空，无需改。

后端 Rust 代码零改动。

## 验证

1. `powershell -File scripts\publish.ps1 -Edition pure -SkipBuild` 类快速迭代 + 三版各完整跑一次（cargo 只需一次，用 -SkipBuild 复用 exe）。
2. 每版解包后在临时目录启动 exe（7778），Playwright 验证：
   - 三版共同：`/office?url=/samples/demo.docx` 打开渲染正常、**中文无方块**（字体解耦生效点：wordcraft 装字体、deckcraft 重排）。
   - pure：无悬浮窗、无产品坞、`/api/plugins` 返回空、`/api/ai/chat` 返回 503。
   - dsh：无悬浮窗；assets 内 plugins 为空、有 skills/commands；`/api/skills?file=word/SKILL.md` 200、`/api/assets/file?path=commands/commands-wordcraft.json` 200；`/api/plugins` 返回空。
   - full 回归：悬浮窗 + AI 助手照常。
3. 按 workspace 规则对三个 zip 做全量脱敏检查（无本机路径/邮箱/token）。

## 交付物

- dist 下三个 zip：artcraft-office-pure-*.zip / artcraft-office-dsh-*.zip / artcraft-office-full-*.zip。
