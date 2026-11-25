export interface DocMeta {
  ext: string
  mime: string
  size: number | null
  supported: boolean
  /** 旧格式（doc/xls/ppt/csv）经后端 LibreOffice 自动转换而来 */
  converted: boolean
}

import { apiUrl, readError } from './base'

export async function fetchMeta(url: string, signal?: AbortSignal): Promise<DocMeta> {
  const res = await fetch(`${apiUrl('doc/meta')}?url=${encodeURIComponent(url)}`, { signal })
  if (!res.ok) throw new Error(await readError(res))
  return (await res.json()) as DocMeta
}

export interface FetchProgress {
  /** 已接收字节数 */
  loaded: number
  /** 总字节数；上游未回 Content-Length 时为 null */
  total: number | null
  /** 距开始请求的毫秒数 */
  elapsedMs: number
}

/** 流式拉取代理正文：分块读取并回报进度，避免大文档整包等待时界面假死 */
export async function fetchBinary(
  url: string,
  signal?: AbortSignal,
  onProgress?: (p: FetchProgress) => void,
): Promise<ArrayBuffer> {
  const res = await fetch(`${apiUrl('doc/proxy')}?url=${encodeURIComponent(url)}`, { signal })
  if (!res.ok) throw new Error(await readError(res))
  if (!res.body) return res.arrayBuffer()

  const total = res.headers.has('content-length') ? Number(res.headers.get('content-length')) : null
  const reader = res.body.getReader()
  const start = performance.now()
  const chunks: Uint8Array[] = []
  let loaded = 0
  for (;;) {
    const { done, value } = await reader.read()
    if (done) break
    chunks.push(value)
    loaded += value.length
    onProgress?.({ loaded, total, elapsedMs: performance.now() - start })
  }

  const out = new Uint8Array(loaded)
  let offset = 0
  for (const chunk of chunks) {
    out.set(chunk, offset)
    offset += chunk.length
  }
  return out.buffer
}

/** 保存上报禁用标记：后端未配 SAVE_API_TOKEN（403）或不可达时置位，本次会话不再重试 */
let pushDisabled = false

/**
 * 保存时把最新文档字节上报到后端内存（拉模式）：
 * 第三方系统凭 SAVE_API_TOKEN 调 GET /api/save/latest{/file} 拉取，
 * 编辑器页面不做任何第三方回调注入。后端未启用时静默跳过。
 */
export async function pushLatestSave(name: string, saveAs: boolean, bytes: ArrayBuffer): Promise<void> {
  if (pushDisabled) return
  try {
    const res = await fetch(
      `${apiUrl('save/latest')}?name=${encodeURIComponent(name)}&saveAs=${saveAs}`,
      { method: 'POST', body: bytes },
    )
    if (res.status === 403 || res.status === 404) pushDisabled = true
  } catch {
    pushDisabled = true
  }
}
