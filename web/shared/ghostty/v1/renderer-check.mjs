import assert from 'node:assert/strict'
import fs from 'node:fs'

// Exercise the shared module with the actual pinned runtime from the page.
export async function verifyRenderer(js) {
  const read = file=>fs.readFileSync(new URL(file,import.meta.url),'utf8').replaceAll('export ','')
  const adapter = read('ghostty.mjs')
  const code = `(async()=>{
    ${adapter}
    ${read('frames.mjs')}
    await GhosttyWeb.init()
    const host = document.createElement('div')
    host.style.width = '350px'
    document.body.append(host)
    let time = 0
    const term = new GhosttyWeb.Terminal({cols:36,rows:6,fontSize:14,theme:{background:'#132738',foreground:'#ffffff',cursor:'#f0cc09'}})
    const api = openGhostty(term,host,{rows:6,now:()=>time})
    const before = scrollY
    const focused = document.activeElement
    await new Promise(requestAnimationFrame)
    if (focused!==document.activeElement || scrollY!==before) throw Error('Unexpected focus or scroll')
    term.write('test> ')
    const colors = await checkPulse(term,host,x=>time=x)
    api.paint({output:['sample'],prefix:'test> ',text:'abcdef',cursor:2})
    const cursor = ()=> { const {x,y}=term.wasmTerm.getCursor();return [x,y] }
    const initial = cursor()
    host.style.width='160px'
    api.fit()
    const n=term.cols
    api.paint({output:['sample'],prefix:'test> ',text:'x'.repeat(n),cursor:n})
    const wrapped=cursor()
    host.style.width='350px'
    api.fit()
    const resized=cursor()
    api.dispose()
    api.dispose()
    if (host.hasAttribute('contenteditable') || host.tabIndex!==-1) throw Error('Stale host attributes')
    const passive = new GhosttyWeb.Terminal({cols:32,rows:3})
    const output = openGhostty(passive,host,{editable:false,rows:3})
    passive.write('display')
    const inert = host.inert && passive.options.disableStdin
    output.dispose()
    host.remove()
    return {colors,initial,n,wrapped,resized,inert,children:host.children.length}
  })()`
  const result = await js(code)
  console.log("Ghostty pulse, movement, wrapping, resize and disposal passed",result.colors)
  assert.deepEqual(result.initial,[8,1])
  assert.deepEqual(result.wrapped,[6,2])
  assert.deepEqual(result.resized,[result.n+6,1])
  assert.equal(result.inert,true)
  assert.equal(result.children,0)
}
