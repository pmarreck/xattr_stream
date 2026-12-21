import fs from 'node:fs'
import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'

const read = p => fs.readFileSync(p,'utf8')
const escape = s => s.replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('"','&quot;')
const html = input => execFileSync('pandoc', ['-f','gfm','-t','html5','--wrap=none','--no-highlight'],
  {input,encoding:'utf8'})
const md = read('README.md')
const [intro, reference] = md.split('\n## CLI\n')
assert(reference, 'Missing CLI reference')
const paragraphs = intro.split('\n\n')
const lead = paragraphs.find(p => p.startsWith('**'))
const example = intro.match(/```sh\n([\s\S]*?)\n```/)[1]
const warning = paragraphs.find(p => p.includes('--preserve-quarantine'))
const table = paragraphs.find(p => p.startsWith('| OS |'))
const setup = paragraphs[paragraphs.indexOf(lead)+1]
assert(lead && setup && warning && table, 'Missing README opening, instructions, warning or OS table')
const description = lead.split('**')[1]
const licenses = [
  ['xattr_stream','LICENSE'], ['printable-binary','printable-binary-LICENSE'],
  ['Zig 0.16.0','web/zig-LICENSE'], ['ghostty-web 0.4.0','package/LICENSE'], ['Ghostty','web/ghostty-LICENSE']
].map(([name,path]) => name+'\n\n'+read(path)).join('\n\n')
const js = ['codec','tree','demo','cli','engine','shared/ghostty/v1/ghostty','terminal','app'].map(name => read('web/'+name+'.mjs')).join('\n')
const pieces = {
  URL:'https://pmarreck.github.io/xattr_stream/',
  DESCRIPTION:escape(description),
  META:JSON.stringify({title:'xattr_stream',description,source:'README.md'}).replaceAll('<','\\u003c'),
  LEAD:html(lead), SETUP:html(setup), WARNING:html(warning), EXAMPLE:escape(example),
  TABLE:html(table), REFERENCE:html('## CLI\n'+reference),
  ICON:read('web/icon.svg').replace(/<\/?svg[^>]*>/g,''),
  CSS:read('web/page.css').replace('@@PHOTO@@',encodeURIComponent(read('web/photo.svg').trim())), LICENSES:escape(licenses+'\n\n'+read('web/elm-licenses')), ELM:read('web/elm.js'),
  GHOSTTY:read('package/dist/ghostty-web.umd.cjs'),
  APP:js.replace('@@CLI@@',fs.readFileSync('zig-out/bin/cli.wasm').toString('base64')).replace('@@WASM@@',fs.readFileSync('zig-out/bin/attributes.wasm').toString('base64'))
}
const page = read('web/page.html').replace(/@@([A-Z]+)@@/g,(_,key) => {
  assert(pieces[key], 'Missing '+key)
  return pieces[key]
})
const markup = page.split('<script>')[0]
for (const [,id] of markup.matchAll(/href="#([^"]+)"/g)) {
  assert(markup.includes('id="'+id+'"'), 'Missing anchor #'+id)
}
assert(!markup.includes('<img '), 'Do not embed remote badges')
fs.writeFileSync(process.argv[2]+'/README.html',page)
