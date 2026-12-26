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
  const label = 'v' + match[1] + (match[2] ? ' Preview ' + match[2] : release.prerelease ? ' RC' : '')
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

export function renderArchive(html, previous) {
  const root = 'https://github.com/belankus/Shotbase/releases/'
  const cards = []
  for (const release of previous) {
    const tag = release.tag_name
    if (release.draft || !release.published_at || !/^v\d+\.\d+\.\d+(-preview\.\d+)?$/.test(tag)) continue
    const day = new Date(release.published_at)
    const date = locale => day.toLocaleDateString(locale, {dateStyle: 'long', timeZone: 'UTC'})
    const base = 'Shotbase-' + tag.slice(1) + '-x64'
    const links = []
    for (const [name, label] of [[base+'.msi', 'MSI'], [base+'.zip', 'ZIP'], ['SHA256SUMS.txt', 'SHA-256']]) {
      if (release.assets.some(a => a.name === name && a.state === 'uploaded' && a.size > 0)) {
        links.push('<a href="' + root + 'download/' + tag + '/' + name + '">' + label + '</a>')
      }
    }
    const badge = release.prerelease || tag.includes('-preview.')
      ? '<span class="tag preview">Preview</span>'
      : '<span class="tag"><span lang="en">Stable</span><span lang="id">Stabil</span></span>'
    cards.push(`<article>
<div class="line"><h2>${tag.replace('-preview.', ' Preview ')} ${badge}</h2>
<time datetime="${day.toISOString().slice(0,10)}"><span lang="en">${date('en-US')}</span><span lang="id">${date('id-ID')}</span></time></div>
<div class="files">${links.join('')}<a href="${root}tag/${tag}"><span lang="en">Release notes ↗</span><span lang="id">Catatan rilis ↗</span></a></div>
</article>`)
  }
  const block = /<!-- releases:start -->[\s\S]*?<!-- releases:end -->/
  if (!block.test(html)) throw Error('Missing release archive markers')
  const empty = '<p lang="en">No earlier releases yet.</p><p lang="id">Belum ada rilis terdahulu.</p>'
  return html.replace(block, '<!-- releases:start -->\n' + (cards.join('\n') || empty) + '\n<!-- releases:end -->')
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  // The deployment workflow sorts public releases by publication time, newest first.
  const [release, ...previous] = JSON.parse(readFileSync(process.argv[2], 'utf8'))
  const page = 'website/index.html'
  const archive = 'website/releases.html'
  writeFileSync(page, renderRelease(readFileSync(page, 'utf8'), release))
  writeFileSync(archive, renderArchive(readFileSync(archive, 'utf8'), previous))
  console.log('Website prepared for', release.tag_name)
}
