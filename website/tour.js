const el = id => document.getElementById(id)
const idPages = {
  gallery: ['Galeri Shotbase', 'Coba ketik “VS Code” atau “Showcase-0” di kolom pencarian. Pencarian dan filter aplikasi memakai 9 file contoh. Pilih Perbesar untuk melihat tangkapan layar asli.'],
  preview: ['Panel detail Showcase-0.png', 'Panel kanan menampilkan ukuran, waktu, aplikasi, dan lokasi file. Di Shotbase, pilih Add favorite atau centang beberapa koleksi sekaligus.'],
  folders: ['Pengaturan subfolder Shotbase', 'Di contoh ini, Shotbase memantau Projects dan melewati Private. Tanda minus pada Work berarti hanya sebagian subfolder yang dipantau.'],
  settings: ['Pengaturan Shotbase', 'Di Settings, pilih tema, atur apakah Shotbase berjalan di latar belakang, dan kelola folder screenshot. Tekan Alt + S di aplikasi untuk membuka halaman ini.']
}
const apps = ['Microsoft Edge','VS Code','File Explorer']
const files = [0,1,0,2,0,0,1,0,2].map((app,i)=>({
  name:'Showcase-'+i+'.png', app:apps[app], day:i<6?'Today':'Yesterday'
}))
const query = el('query'), select = el('apps'), results = el('results')
for(const app of [...apps].sort()) select.add(new Option(app,app))
let page = 'gallery', dark = false
function search(){
  const terms = query.value.toLowerCase().trim().split(/\s+/)
  results.hidden = !terms[0] && !select.value
  el('first').hidden = !results.hidden
  results.replaceChildren()
  if(results.hidden) return
  const matches = files.filter(file => (!select.value || select.value===file.app) &&
    terms.every(term => (file.name+' '+file.app).toLowerCase().includes(term)))
  for(const day of ['Today','Yesterday']){
    const group = matches.filter(file=>file.day===day)
    if(!group.length) continue
    const label = document.createElement('b'), grid = document.createElement('div')
    label.textContent = (isId ? indonesian[day] : day)+'  '+group.length
    grid.className = 'matches'
    for(const file of group){
      const card = document.createElement('div'), image = document.createElement('i')
      image.style.backgroundImage = `url("${file.name}")`
      card.append(image,file.app+' · '+file.name)
      grid.append(card)
    }
    results.append(label,grid)
  }
  if(!matches.length) results.textContent=isId ? 'Tidak ada hasil. Coba kata lain atau pilih Semua aplikasi.' : 'No results. Try another search or select All apps.'
  results.scrollTop=0
}
function show(next){
  page=next
  const pages = isId ? idPages : enPages
  const src=(dark?'Dark':'Light')+'-100-'+page+'.png'
  el('screen').src=el('full').href=src
  el('screen').alt=pages[page][0]+(isId ? (dark?' dalam tema gelap':' dalam tema terang') : (dark?' in dark mode':' in light mode'))
  el('hint').textContent=pages[page][1]
  el('controls').hidden=page!=='gallery'
  el('back').hidden=page==='gallery'
  el('back').className=page==='preview'?'preview':''
  el('theme').setAttribute('aria-pressed',String(dark))
  el('theme').textContent=isId ? (dark?'☀ Terang':'☾ Gelap') : (dark?'☀ Light':'☾ Dark')
  document.querySelector('.screen').classList.toggle('dark',dark)
  for(const tab of document.querySelectorAll('[data-page]')){
    tab.setAttribute('aria-pressed',String(tab.dataset.page===page))
  }
}
for(const tab of document.querySelectorAll('[data-page]')){
  tab.onclick=()=>show(tab.dataset.page)
}
el('theme').onclick=()=>{dark=!dark;show(page)}
el('first').onclick=()=>show('preview')
el('settings').onclick=()=>show('settings')
el('back').onclick=()=>show('gallery')
query.oninput=select.onchange=search
const enPages = {
  gallery: ['Shotbase gallery', 'Try searching for “VS Code” or “Showcase-0”. Search and app filters use nine sample files. Select Full size to see the original screenshot.'],
  preview: ['Details for Showcase-0.png', 'The right panel shows the file size, time, app, and location. In Shotbase, select Add favorite or choose multiple collections.'],
  folders: ['Shotbase subfolder settings', 'Shotbase watches Projects and skips Private in this example. The minus sign next to Work means only some subfolders are monitored.'],
  settings: ['Shotbase settings', 'Choose a theme, set whether Shotbase runs in the background, and manage screenshot folders. Press Alt + S in the app to open Settings.']
}
const language = el('language')
let isId = false
// Keep the original English text nodes so switching languages preserves links and controls.
const translations = []
function register(node, key) {
  const original = node[key]
  const text = original.trim()
  if (Object.hasOwn(indonesian, text)) {
    translations.push(() => {
      node[key] = isId ? original.replace(text, indonesian[text]) : original
    })
  }
}
const walker = document.createTreeWalker(document, NodeFilter.SHOW_TEXT)
while (walker.nextNode()) register(walker.currentNode, 'nodeValue')
for (const node of document.querySelectorAll('[aria-label], [placeholder], [data-view] img')) {
  for (const attr of node.attributes) {
    if (['aria-label', 'placeholder', 'alt'].includes(attr.name)) register(attr, 'value')
  }
}
function applyLanguage(code) {
  isId = code === 'id'
  document.documentElement.lang = language.value = isId ? 'id' : 'en'
  document.title = isId ? 'Shotbase — Galeri screenshot untuk Windows 11' : 'Shotbase — Screenshot organizer for Windows 11'
  translations.forEach(update => update())
  show(page)
  search()
}
language.onchange = () => {
  applyLanguage(language.value)
  try { localStorage.setItem('shotbase.language', language.value) } catch {}
}
let preferred = 'en'
try { preferred = localStorage.getItem('shotbase.language') || 'en' } catch {}
applyLanguage(preferred)

for (const button of document.querySelectorAll('[data-shot]')) {
  button.addEventListener('click', () => {
    for (const item of document.querySelectorAll('[data-shot]')) {
      item.setAttribute('aria-pressed', String(item === button))
    }
    for (const view of document.querySelectorAll('[data-view]')) {
      view.hidden = view.dataset.view !== button.dataset.shot
    }
  })
}
