/**
 * 发布分版（构建期由 VITE_EDITION 环境变量决定，默认 full）：
 * full = 完全版（悬浮窗 + AI 助手 + 插件市场 + 设置面板）
 * pure = 纯净版（纯 Office，无 AI / 插件 UI，也不打 assets）
 * dsh  = DSH 插件版（纯净版 + skills/commands 资源，按 DSH 插件格式部署进 DSH，引擎即 DSH 本身）
 */
export const EDITION = (import.meta.env.VITE_EDITION ?? 'full') as 'full' | 'pure' | 'dsh'
/** 完全版专属 UI（悬浮窗/助手/设置/产品坞）开关：非完全版一律隐藏 */
export const AI_UI_ENABLED = EDITION === 'full'
