// convert-svc sidecar：旧格式（doc/xls/ppt/csv）→ OOXML 的本地转换服务。
// 协议由后端 src/convert.rs 定义：
//   1. `node svc.js` 启动后向 stdout 打印一行 PORT=<port>（后端据此发现端口）
//   2. stdin 关闭（父进程退出）时自动退出
//   3. POST /convert?from=<ext>&to=<ext>，body 为源文件字节；200 = 转换后字节，非 200 = 文本错误
const http = require('node:http')
const fs = require('node:fs')
const os = require('node:os')
const path = require('node:path')
const { createConverter } = require('@deepseek-ai/libreoffice-kit')

// 转换串行执行（引擎与临时目录都不支持并发），converter 跨请求复用以共享字体缓存
let converterPromise = null
let chain = Promise.resolve()

function getConverter() {
  converterPromise ??= createConverter({ timeoutMs: 120000 })
  return converterPromise
}

async function convert(from, to, bytes) {
  // kit 转换矩阵不收 CSV 输入（只能导出），明确拒绝，后端会把该错误带给前端
  if (!['doc', 'xls', 'ppt'].includes(from)) {
    throw new Error(`不支持的输入格式 .${from}（csv 请另存为 xlsx 后打开）`)
  }
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'artcraft-convert-'))
  const input = path.join(dir, `input.${from}`)
  const output = path.join(dir, `output.${to}`)
  try {
    fs.writeFileSync(input, bytes)
    const converter = await getConverter()
    await converter.convert({ inputPath: input, outputPath: output })
    return fs.readFileSync(output)
  } finally {
    fs.rmSync(dir, { recursive: true, force: true })
  }
}

const server = http.createServer((req, res) => {
  const url = new URL(req.url, 'http://127.0.0.1')
  if (req.method !== 'POST' || url.pathname !== '/convert') {
    res.writeHead(404).end('not found')
    return
  }
  const from = url.searchParams.get('from') ?? ''
  const to = url.searchParams.get('to') ?? ''
  const chunks = []
  req.on('data', (c) => chunks.push(c))
  req.on('end', () => {
    chain = chain
      .then(() => convert(from, to, Buffer.concat(chunks)))
      .then(
        (out) => res.writeHead(200, { 'content-type': 'application/octet-stream' }).end(out),
        (err) => res.writeHead(500).end(String(err?.message ?? err)),
      )
  })
})

server.listen(0, '127.0.0.1', () => {
  console.log(`PORT=${server.address().port}`)
})

// 父进程（后端）退出 → stdin 关闭 → 收尾退出，避免孤儿进程
process.stdin.on('end', shutdown)
process.stdin.on('close', shutdown)
process.stdin.resume()

async function shutdown() {
  try {
    server.close()
    await (await getConverter()).dispose()
  } catch {
    // 忽略收尾错误
  }
  process.exit(0)
}
