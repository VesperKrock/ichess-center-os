import assert from 'node:assert/strict'
import { test } from 'node:test'
import { readFileSync, readdirSync } from 'node:fs'
import { createHash } from 'node:crypto'
import { runInNewContext } from 'node:vm'

const assets = new URL('../src/assets/module-icons/v2/', import.meta.url)
const read = url => readFileSync(url, 'utf8').replaceAll('\r\n', '\n')
const sha256 = text => createHash('sha256').update(text).digest('hex')
const provenance = JSON.parse(read(new URL('provenance.json', assets)))
const expected = {
  'hoc-vien': 'hoc-vien.svg', 'khach-hang-tu-van': 'khach-hang.svg',
  'hoc-phi': 'hoc-phi.svg', 'bang-diem-danh': 'bang-diem-danh.svg',
  'thoi-khoa-bieu': 'lich-lam-viec-tuan.svg', 'nhom-tai-chinh': 'so-quy-thu-chi.svg',
  'bao-cao': 'bao-cao.svg', 'kho-hang': 'kho-hang.svg', 'cai-dat-co-so': 'cai-dat-co-so.svg',
}

test('all nine approved shapes survive both color substitutions exactly', () => {
  assert.equal(provenance.icons.length, 9)
  assert.equal(provenance.sourceZipSha256, 'c304cc6de619a6ba242f80ff9d327dbb7965186455d36827f7af8c9463cc53df')
  for (const theme of ['light', 'dark']) {
    assert.deepEqual(readdirSync(new URL(`${theme}/`, assets)).sort(), Object.values(expected).sort())
    const primary = theme === 'light' ? '#171717' : '#FFFFFF'
    for (const icon of provenance.icons) {
      assert.equal(expected[icon.moduleId], icon.file)
      const svg = read(new URL(`${theme}/${icon.file}`, assets))
      assert.equal(sha256(svg.replaceAll(primary, '#3F5567')), icon.sourceSha256,
        `${theme}/${icon.file}: geometry, stroke, opacity and accent must match approved source`)
      assert.equal(sha256(svg), icon.variants[theme])
      assert.deepEqual([...new Set(svg.match(/#[\da-f]{6}/gi))].sort(), [primary, '#FF5A3C'].sort())
      assert.match(svg, /viewBox="0 0 216 216"/)
      assert(!/<(?:image|script|foreignObject|filter)\b|\bon\w+\s*=|(?:href|url)\s*[=(]/i.test(svg))
    }
  }
})

test('runtime resolver requires each caller to select its effective surface', () => {
  const source = read(new URL('../src/dashboard-module-icons.js', import.meta.url))
    .replace(/^import (\w+) from '([^']+)'$/gm, (_, name, asset) => `const ${name} = ${JSON.stringify(asset)}`)
    .replaceAll('export ', '')
  const context = {}
  runInNewContext(source + '\nglobalThis.resolveIcon = getDashboardModuleIcon', context)
  for (const [id, file] of Object.entries(expected)) {
    assert.equal(context.resolveIcon(id), undefined, 'No implicit global theme or surface')
    assert.equal(context.resolveIcon(id, 'light'), `./assets/module-icons/v2/light/${file}`)
    assert.equal(context.resolveIcon(id, 'dark'), `./assets/module-icons/v2/dark/${file}`)
    assert.equal(context.resolveIcon(id, 'unknown'), undefined, 'Unknown surface needs caller configuration')
  }
  assert.equal(context.resolveIcon('unknown'), undefined)
})
