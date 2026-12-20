// Run against the Nix output or pass the public URL. Chromium runs with a fresh profile.
import {spawn} from 'node:child_process'
import fs from 'node:fs'
import assert from 'node:assert/strict'
import path from 'node:path'
import {pathToFileURL} from 'node:url'

const url = process.argv[2] || pathToFileURL(path.resolve('.nix-out/pages/README.html')).href
fs.mkdirSync('.build-work',{recursive:true})
const profile = fs.mkdtempSync(path.resolve('.build-work/pages-browser-'))
console.log(profile)
const browser = spawn('chromium', [
  '--headless','--disable-gpu','--no-first-run','--disable-background-networking',
  '--remote-debugging-pipe','--user-data-dir='+profile,'about:blank'
],{stdio:['ignore','ignore','ignore','pipe','pipe']})

let id = 0, buffer = '', onLoad
const callbacks = new Map(), requests = new Set()
browser.stdio[4].setEncoding('utf8').on('data',data => {
  buffer += data
  while (buffer.includes('\0')) {
    const i = buffer.indexOf('\0'), msg = JSON.parse(buffer.slice(0,i))
    buffer = buffer.slice(i+1)
    if (msg.method === 'Page.loadEventFired') onLoad?.()
    if (msg.method === 'Network.requestWillBeSent') requests.add(msg.params.request.url)
    if (msg.method === 'Runtime.exceptionThrown') console.error(msg.params.exceptionDetails.exception?.description)
    callbacks.get(msg.id)?.(msg)
    callbacks.delete(msg.id)
  }
})
function send(method,params={},sessionId) {
  return new Promise((resolve,reject) => {
    callbacks.set(++id, m => m.error ? reject(Error(m.error.message)) : resolve(m.result))
    browser.stdio[3].write(JSON.stringify({id,method,params,sessionId})+'\0')
  })
}

try {
  const {targetId} = await send('Target.createTarget',{url:'about:blank'})
  const {sessionId} = await send('Target.attachToTarget',{targetId,flatten:true})
  const dom = (m,a) => send(m,a,sessionId)
  const js = async expression => {
    const r = await dom('Runtime.evaluate',{expression,returnByValue:true,awaitPromise:true})
    if (r.exceptionDetails) throw Error(r.exceptionDetails.exception?.description || r.exceptionDetails.text)
    return r.result.value
  }
  const ready = async condition => {
    for (let i=0;i<300;i++) {
      if (await js(condition)) return
      await js('new Promise(requestAnimationFrame)')
    }
    throw Error('Page did not reach '+condition)
  }
  await dom('Page.enable')
  await dom('Runtime.enable')
  await dom('Network.enable')
  for (const width of [1360,390,320]) {
    const desktop = width > 900, fallback = width === 320
    await dom('Emulation.setDeviceMetricsOverride',{width,height:desktop ? 1180 : 844,deviceScaleFactor:1,mobile:!desktop})
    await dom('Emulation.setTouchEmulationEnabled',{enabled:!desktop})
    await dom('Emulation.setScriptExecutionDisabled',{value:fallback})
    const loaded = new Promise(resolve => { onLoad = resolve })
    const nav = await dom('Page.navigate',{url:url+'?w='+width})
    assert(!nav.errorText,nav.errorText)
    await loaded
    // Restore the test driver's ability to evaluate expressions after a scriptless load.
    if (fallback) await dom('Emulation.setScriptExecutionDisabled',{value:false})
    assert.equal(await js('location.search'),'?w='+width)
    await js('window.runtime')
    await js('window.el = id => document.getElementById(id); true')
    assert.equal(await js('el("example").textContent.includes("00ff41") && !!el("library")'),true)
    assert.equal(await js('document.documentElement.scrollWidth <= innerWidth'),true)
    assert.equal(await js('el("live").hidden'),fallback)
    assert.equal(await js('el("fallback").hidden'),!fallback)
    assert.equal(await js('getComputedStyle(document.querySelector("summary")).cursor'),'pointer')
    const screenshot = async name => {
      const {data} = await dom('Page.captureScreenshot',{captureBeyondViewport:true,clip:{x:0,y:0,width,height:desktop?1180:1900,scale:1}})
      fs.writeFileSync(profile+'/'+name+'.png', Buffer.from(data,'base64'))
    }
    await screenshot('initial-'+width)
    if (fallback) {
      assert.equal(await js('typeof window.runtime'),'undefined')
      console.log(width,'static fallback passed')
      continue
    }
    assert.equal(await js('!!document.querySelector("#tty textarea") && !el("terminal").hidden'),true)
    assert.equal(await js('el("tty").contains(document.activeElement)'),desktop)
    assert.equal(await js('scrollY'),0)
    await js('el("next").click()')
    assert.equal(await js('el("archive").open && el("json").textContent.includes("·ŻA") && !el("json").textContent.includes("quarantine")'),true)
    await js('el("next").click()')
    assert.match(await js('el("message").textContent'),/without metadata/)
    await js('el("next").click();el("next").click()')
    assert.match(await js('el("message").textContent'),/Verified 3/)
    await js('el("bytes").value="ff0";el("bytes").dispatchEvent(new Event("input"))')
    assert.equal(await js('el("run").disabled'),true)
    await js('el("bytes").value="00 fe 41";el("from").value=2;el("to").value=1;el("keep").click()')
    if (desktop) {
      await js('el("tty").focus()')
      for (const key of ['r','u','n','Enter']) {
        const enter = key === 'Enter'
        await dom('Input.dispatchKeyEvent',{
          type:'keyDown',key,code:enter ? key : 'Key'+key.toUpperCase(),
          windowsVirtualKeyCode:enter ? 13 : key.toUpperCase().charCodeAt(0),text:enter ? '\r' : key
        })
        await dom('Input.dispatchKeyEvent',{type:'keyUp',key})
      }
    } else await js('el("run").click()')
    await ready('el("step").textContent==="4 / 4"')
    assert.match(await js('el("message").textContent'),/Verified 4/)
    const result = await js('el("data").textContent')
    for (const key of ['00 fe 41','photo.jpg:com.apple.metadata꞉','com.apple.metadata:','com.apple.quarantine']) assert(result.includes(key),key)
    assert.equal(await js('document.documentElement.scrollWidth <= innerWidth'),true)
    await screenshot('inspect-'+width)
    await js('el("reset").click()')
    assert.equal(await js('el("bytes").value==="00 ff 41" && !el("keep").checked && el("step").textContent==="0 / 4" && !el("json").textContent.includes("photo.jpg")'),true)
    console.log(width,'round trips, controls, focus and reset passed')
  }
  for (const request of requests) {
    if (request.startsWith("data:application/wasm;base64,AGFzbQ")) continue // embedded Ghostty
    const asset = new URL(request)
    assert.equal(asset.origin,new URL(url).origin)
    assert(['README.html','icon.png','icon.svg'].includes(asset.pathname.split('/').at(-1)),asset.pathname.slice(0,100))
  }
} finally {
  await send('Browser.close')
}
