import { readFileSync, writeFileSync } from 'node:fs'
import { pathToFileURL } from 'node:url'

export function renderRelease(html, release) {
  const tag = release.tag_name
  const match = /^v(\d+\.\d+\.\d+)(?:-preview\.(\d+))?$/.exec(tag)
  if (!match || release.draft || !release.published_at) throw Error('Expected a published Shotbase release')
  const base = 'Shotbase-' + tag.slice(1) + '-x64'
  const files = [base + '.msi', base + '.zip', 'SHA256SUMS.txt']
  const root = 'https://github.com/belankus/Shotbase/releases/'
  for (const name of files) {
    if (!release.assets.some(a => a.name === name && a.state === 'uploaded' && a.size > 0)) {
      throw Error('Missing or incomplete asset: ' + name)
    }
  }
  const label = 'v' + match[1] + (match[2] ? ' Preview ' + match[2] : '')
  function replaceOne(pattern, value) {
    if (html.match(pattern)?.length !== 1) throw Error('Unexpected website markup: ' + pattern)
    html = html.replace(pattern, value)
  }
  replaceOne(/<a class="badge" href="[^"]+">[^<]+<\/a>/g,
    '<a class="badge" href="' + root + 'tag/' + tag + '">' + label + '</a>')
  for (const name of files) {
    const suffix = name.endsWith('.msi') ? '\\.msi' : name.endsWith('.zip') ? '\\.zip' : '/SHA256SUMS\\.txt'
    replaceOne(new RegExp('href="[^"]+/releases/download/[^"]+' + suffix + '"', 'g'),
      'href="' + root + 'download/' + tag + '/' + name + '"')
  }
  return html
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const release = JSON.parse(readFileSync(process.argv[2], 'utf8'))
  const page = 'website/index.html'
  writeFileSync(page, renderRelease(readFileSync(page, 'utf8'), release))
  console.log('Website prepared for', release.tag_name)
}
