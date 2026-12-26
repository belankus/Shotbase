import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { renderRelease, renderArchive } from '../.github/website-release.mjs'

const html = readFileSync(new URL('../website/index.html', import.meta.url), 'utf8')
function fixture(version) {
  const base = 'Shotbase-' + version + '-x64'
  return { tag_name: 'v' + version, published_at: '2026-12-19T00:00:00Z', draft: false,
    assets: [base + '.msi', base + '.zip', 'SHA256SUMS.txt'].map(name => ({name, state:'uploaded', size:1})) }
}
for (const version of ['0.2.0-preview.10', '1.0.0']) {
  test(version, () => {
    const release = fixture(version)
    const page = renderRelease(html, release)
    assert.ok(page.includes('/tag/v' + version + '">v' + version.replace('-preview.', ' Preview ') + '</a>'))
    for (const {name} of release.assets) assert.ok(page.includes('/download/v' + version + '/' + name + '"'))
    assert.equal(renderRelease(page, release), page)
  })
}
test('reject drafts, unexpected tags and incomplete uploads', () => {
  const release = fixture('1.0.0')
  for (const change of [{draft:true}, {tag_name:'v1/invalid'}, {assets:release.assets.slice(1)}]) {
    assert.throws(() => renderRelease(html, {...release, ...change}))
  }
})

test('capture guidance and Store privacy remain accessible after rendering', () => {
  const page = renderRelease(html, fixture('1.0.0'))
  const translations = readFileSync(new URL('../website/translations.js', import.meta.url), 'utf8')
  const privacy = readFileSync(new URL('../website/privacy.html', import.meta.url), 'utf8')
  const faq = page.match(/<summary>([^<]*take a screenshot[^<]*)<\/summary><p>([^<]*)<\/p>/)
  assert.ok(faq)
  for (const text of faq.slice(1)) assert.ok(translations.includes(JSON.stringify(text) + ':'))
  assert.ok(page.includes("href='/privacy'"))
  assert.match(privacy, /Screenshot capture/)
  assert.match(privacy, /clipboard history/)
})

const archive = readFileSync(new URL('../website/releases.html', import.meta.url), 'utf8')

test('homepage retains Store and archive links after release updates', () => {
  const page = renderRelease(html, fixture('1.0.0'))
  assert.ok(page.includes('https://apps.microsoft.com/detail/9NB48KCQLWFK'))
  assert.ok(page.includes("href='/releases'"))
})

test('archive shows published builds and only available assets', () => {
  const stable = fixture('0.2.0')
  const preview = fixture('0.1.2-preview.3')
  preview.assets.pop()
  const releases = [stable, preview, {...fixture('0.4.0'),draft:true},
    {...fixture('0.5.0'),published_at:null}, fixture('0.6.0<script>')]
  const page = renderArchive(archive, releases)
  assert.equal(page.match(/<article>/g).length, 2)
  assert.ok(page.includes('v0.1.2 Preview 3'))
  assert.ok(page.includes('/download/v0.2.0/SHA256SUMS.txt'))
  assert.ok(!page.includes('/download/v0.1.2-preview.3/SHA256SUMS.txt'))
  assert.equal(renderArchive(page, releases), page)
  assert.ok(!renderArchive(page, []).includes('<article>'))
})

test('numeric release candidates carry a visible label until promoted', () => {
  const release = fixture('0.4.0')
  const rc = renderRelease(html, {...release, prerelease:true})
  assert.ok(rc.includes('/tag/v0.4.0">v0.4.0 RC</a>'))
  assert.ok(rc.includes('/download/v0.4.0/Shotbase-0.4.0-x64.msi'))
  assert.ok(renderRelease(rc, release).includes('/tag/v0.4.0">v0.4.0</a>'))
})
