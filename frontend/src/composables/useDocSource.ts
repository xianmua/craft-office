import { ref } from 'vue'

export type DocKind = 'docx' | 'xlsx' | 'pptx' | 'pdf' | 'unknown'

const EXT_MAP: Record<string, DocKind> = {
  docx: 'docx',
  doc: 'docx',
  xlsx: 'xlsx',
  xls: 'xlsx',
  csv: 'xlsx',
  pptx: 'pptx',
  ppt: 'pptx',
  pdf: 'pdf',
}

export function kindOfUrl(raw: string): DocKind {
  const clean = raw.split('#')[0].split('?')[0]
  const ext = clean.slice(clean.lastIndexOf('.') + 1).toLowerCase()
  return EXT_MAP[ext] ?? 'unknown'
}

export function fileNameOf(raw: string): string {
  const clean = raw.split('#')[0].split('?')[0]
  const name = clean.slice(clean.lastIndexOf('/') + 1)
  try {
    return decodeURIComponent(name) || '在线文档'
  } catch {
    return name || '在线文档'
  }
}

/** 双重编码容错：外部平台复制的链接常被多编一层（https%253A%252F%2F...），逐层解码 */
function unfoldUrl(raw: string): string {
  let cur = raw
  // 仅当仍呈"编码后的 ://"形态才继续解，避免误伤正常含 %xx 的链接
  for (let i = 0; i < 5 && /%3a%2f%2f/i.test(cur); i++) {
    let dec: string
    try {
      dec = decodeURIComponent(cur)
    } catch {
      break
    }
    if (dec === cur) break
    try {
      const u = new URL(dec)
      if (!['http:', 'https:'].includes(u.protocol)) break
    } catch {
      break
    }
    cur = dec
  }
  return cur
}

export function useDocSource() {
  const remoteUrl = ref('')
  const kind = ref<DocKind>('unknown')
  const errorText = ref('')

  /** 解析 location.search 中的 url；返回是否可用 */
  function parse(query?: string): boolean {
    remoteUrl.value = ''
    kind.value = 'unknown'
    errorText.value = ''

    const sp = new URLSearchParams(query ?? location.search)
    let raw = (sp.get('url') ?? '').trim()
    if (!raw) {
      errorText.value = '缺少 url 参数，示例：/office?url=https://cdn.example.com/a.docx'
      return false
    }
    raw = unfoldUrl(raw)

    // 站内相对路径（如 /samples/demo.docx）：后端代理支持本地文件，直接放行
    if (raw.startsWith('/')) {
      const detected = kindOfUrl(raw)
      if (detected === 'unknown') {
        errorText.value = `暂不支持的文件类型：.${raw.split('#')[0].split('?')[0].split('.').pop() ?? ''}（当前支持 docx / xlsx / pptx / pdf）`
        return false
      }
      remoteUrl.value = raw
      kind.value = detected
      return true
    }

    let parsed: URL
    try {
      parsed = new URL(raw)
    } catch {
      errorText.value = 'url 参数不是合法的绝对地址'
      return false
    }

    if (!['http:', 'https:'].includes(parsed.protocol)) {
      errorText.value = `不支持的协议：${parsed.protocol}，仅支持 http / https`
      return false
    }

    const detected = kindOfUrl(raw)
    if (detected === 'unknown') {
      const ext = raw.split('#')[0].split('?')[0].split('.').pop() ?? ''
      errorText.value = `暂不支持的文件类型：.${ext}（当前支持 docx / xlsx / pptx / pdf）`
      return false
    }

    remoteUrl.value = raw
    kind.value = detected
    return true
  }

  return { remoteUrl, kind, errorText, parse }
}
