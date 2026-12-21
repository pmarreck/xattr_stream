import {editPrompt,checkCli,press} from './interaction.mjs'
import {verifyRenderer} from './shared/ghostty/v1/renderer-check.mjs'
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
const errors = []
const callbacks = new Map(), requests = new Set()
browser.stdio[4].setEncoding('utf8').on('data',data => {
  buffer += data
  while (buffer.includes('\0')) {
    const i = buffer.indexOf('\0'), msg = JSON.parse(buffer.slice(0,i))
    buffer = buffer.slice(i+1)
    if (msg.method === 'Page.loadEventFired') onLoad?.()
    if (msg.method === 'Network.requestWillBeSent') requests.add(msg.params.request.url)
    if (msg.method === 'Runtime.exceptionThrown') errors.push(msg.params.exceptionDetails.exception?.description || msg.params.exceptionDetails.text)
    if (msg.method === 'Runtime.consoleAPICalled' && msg.params.type==='error') errors.push(msg.params.args.map(a=>a.value))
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

// Drive only elapsed time. Ghostty still paints real animation frames.
function installBlinkClock() {
  window.clock = 0
  performance.now = () => window.clock
  window.blockFrames = async (count = 3) => {
    const canvas = document.querySelector('#tty canvas')
    const frames = []
    for (let i = 0; i < count; i++) {
      if (i) window.clock += 500
      await new Promise(requestAnimationFrame)
      const data = canvas.getContext('2d').getImageData(0,0,canvas.width,canvas.height).data
      // The cursor's gold (#f0cc09) differs from the prompt's yellow.
      let pixels = 0
      for (let p = 0; p < data.length; p += 4) {
        if (data[p] === 240 && data[p+1] === 204 && data[p+2] === 9) pixels++
      }
      frames.push(pixels > 48)
    }
    return frames
  }
}

async function checkCursor(js, focused) {
  const transparent = 'rgba(0, 0, 0, 0)'
  const blink = [true,false,true], steady = [true,true,true]
  const actual = await js(`(async () => {
    const tty = el('tty'), keyboard = tty.querySelector('textarea'), bytes = el('bytes')
    const caret = node => getComputedStyle(node).caretColor
    const focus = node => node.focus({preventScroll:true})
    const result = {host:caret(tty), keyboard:caret(keyboard), field:caret(bytes)!=='${transparent}',
      initial:await blockFrames()}
    focus(tty)
    result.focused = await blockFrames()
    focus(keyboard)
    result.keyboardActive = document.activeElement === keyboard
    // Blur on the off frame so leaving an invisible cursor frozen fails too.
    result.nested = await blockFrames(2)
    // Model losing window activation without moving focus to another field.
    document.hasFocus = () => false
    window.dispatchEvent(new Event('blur'))
    result.inactive = await blockFrames()
    delete document.hasFocus
    window.dispatchEvent(new Event('focus'))
    result.reactivated = await blockFrames()
    focus(bytes)
    result.blurred = await blockFrames()
    focus(tty)
    result.refocused = await blockFrames()
    if (!${focused}) tty.blur()
    return result
  })()`)
  assert.deepEqual(actual, {
    host:transparent, keyboard:transparent, field:true, initial:focused ? blink : steady,
    focused:blink, keyboardActive:true, nested:[true,false], inactive:steady,
    reactivated:blink, blurred:steady, refocused:blink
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
  await dom('Page.addScriptToEvaluateOnNewDocument',{source:'('+installBlinkClock+')()'})
  for (const [width,fallback] of [[1360,false],[390,false],[3440,false],[320,false],[320,true]]) {
    const desktop = width > 900
    await dom('Emulation.setDeviceMetricsOverride',{width,height:width===3440 ? 1440 : desktop ? 1180 : 844,deviceScaleFactor:1,mobile:!desktop})
    await dom('Emulation.setTouchEmulationEnabled',{enabled:!desktop})
    await dom('Emulation.setScriptExecutionDisabled',{value:fallback})
    const loaded = new Promise(resolve => { onLoad = resolve })
    const nav = await dom('Page.navigate',{url:url+'?w='+width+(fallback?"&static":"")})
    assert(!nav.errorText,nav.errorText)
    await loaded
    // Restore the test driver's ability to evaluate expressions after a scriptless load.
    if (fallback) await dom('Emulation.setScriptExecutionDisabled',{value:false})
    assert.equal(await js('location.search'),'?w='+width+(fallback?"&static":""))
    await js("window.setField=(id,value)=>{el(id).value=value; el(id).dispatchEvent(new Event('input',{bubbles:true}))};true")
    if (!fallback) await ready('document.querySelector("#tty canvas") && document.getElementById("data")')
    await js('window.el = id => document.getElementById(id); true')
    assert.equal(await js('el("example").textContent.includes("00ff41") && !!el("library")'),true)
    assert.equal(await js('document.documentElement.scrollWidth <= innerWidth'),true)
    assert.equal(await js('el("live").hidden'),fallback)
    assert.equal(await js('el("fallback").hidden'),!fallback)
    assert.equal(await js('getComputedStyle(document.querySelector("summary")).cursor'),'pointer')
    const screenshot = async name => {
      const {data} = await dom('Page.captureScreenshot',{captureBeyondViewport:true,clip:{x:0,y:0,width,height:width===3440?1440:desktop?1560:2900,scale:1}})
      fs.writeFileSync(profile+'/'+name+'.png', Buffer.from(data,'base64'))
    }
    await screenshot((fallback?"static-":"initial-")+width)
    assert.equal(await js('document.querySelector("footer a").href'),"https://usgraphics.com/products/berkeley-mono")
    assert.equal(await js('getComputedStyle(document.querySelector("#licenses summary")).cursor'),'pointer')
    if (fallback) {
      assert.equal(await js('typeof window.runtime'), 'undefined')
      assert.equal(await js('typeof Elm'), 'undefined')
      console.log(width,'static fallback passed')
      continue
    }
    assert.equal(await js('!!document.querySelector("#tty textarea") && !el("terminal").hidden'),true)
    assert.equal(await js('el("tty").contains(document.activeElement)'),desktop)
    assert.equal(await js('scrollY'),0)
    await checkCursor(js, desktop)
    await js('el("next").click()')
    await ready('el("step").textContent==="1 / 4"')
    assert.equal(await js('el("archive").open && el("json").textContent.includes("·ŻA") && !el("json").textContent.includes("quarantine")'),true)
    await js('el("next").click()')
    await ready('el("step").textContent==="2 / 4"')
    assert.match(await js('el("message").textContent'),/without metadata/)
    await js('el("next").click()')
    await ready('el("step").textContent==="3 / 4"')
    await js('el("next").click()')
    await ready('el("step").textContent==="4 / 4"')
    assert.match(await js('el("message").textContent'),/Verified 3/)
    await js('el("bytes").value="ff0";el("bytes").dispatchEvent(new Event("input"))')
    await ready('el("run").disabled')
    assert.equal(await js('el("run").disabled'),true)
    await js('setField("bytes","00 fe 41");setField("from","2");setField("to","1");el("keep").click()')
    await ready('!el("run").disabled && el("step").textContent==="0 / 4"')
    if (width===1360) await editPrompt(js,dom,ready)
    else await js('el("run").click()')
    await ready('el("step").textContent==="4 / 4"')
    assert.match(await js('el("message").textContent'),/Verified 4/)
    const result = await js('el("data").textContent')
    for (const key of ['00 fe 41','photo.jpg:com.apple.metadata꞉','com.apple.metadata:','com.apple.quarantine']) assert(result.includes(key),key)
    assert.equal(await js('document.documentElement.scrollWidth <= innerWidth'),true)
    await screenshot('inspect-'+width)
    if (width===1360) await checkCli(js,dom,ready)
    await js('el("reset").click()')
    await ready('!el("run").disabled && el("step").textContent==="0 / 4"')
    assert.equal(await js('el("bytes").value==="00 ff 41" && !el("keep").checked && el("step").textContent==="0 / 4" && !el("json").textContent.includes("photo.jpg")'),true)
    if (width===390) {
      await dom('Emulation.setPageScaleFactor',{pageScaleFactor:1.5})
      assert.equal(await js('visualViewport.scale'),1.5)
      await dom('Emulation.setPageScaleFactor',{pageScaleFactor:1})
      const [x,y] = await js(`(()=>{
        const summary=el('licenses').querySelector('summary')
        summary.scrollIntoView({block:'center'})
        const r=summary.getBoundingClientRect(), y=r.top+r.height/2
        for (const px of [r.left+3,r.right-3]) {
          if(getComputedStyle(document.elementFromPoint(px,y)).cursor!=='pointer') throw Error('summary cursor')
        }
        return [r.left+4,y]
      })()`)
      await dom('Input.dispatchTouchEvent',{type:'touchStart',touchPoints:[{x,y}]})
      await dom('Input.dispatchTouchEvent',{type:'touchEnd',touchPoints:[]})
      await ready('el("licenses").open')
      assert.equal(await js('getComputedStyle(document.querySelector("footer a")).display!=="none"'),true)
    }
    console.log(width,'round trips, controls, focus and reset passed')
  }
  await dom('Emulation.setDeviceMetricsOverride',{width:1360,height:900,deviceScaleFactor:1,mobile:false})
  await dom('Emulation.setTouchEmulationEnabled',{enabled:false})
  const fragmentLoaded = new Promise(resolve => { onLoad = resolve })
  await dom('Page.navigate',{url:url+'#cli'})
  await fragmentLoaded
  await ready('document.querySelector("#tty canvas") && document.getElementById("data")')
  assert.equal(await js('location.hash === "#cli" && !document.querySelector("#tty").contains(document.activeElement)'),true)
  assert.deepEqual(await js('blockFrames()'),[true,true,true])
  console.log('Terminal caret colors, painted blink, blur, refocus and fragment focus passed')
  // A click also focuses Ghostty's hidden keyboard input. It must not scroll
  // the terminal out from under a drag when entering via the README link.
  await js(`Object.defineProperty(navigator,'clipboard',{
    value:{writeText:async text => { window.copied = text }}
  }); location.hash = 'demo'`)
  await ready('Math.abs(document.getElementById("demo").getBoundingClientRect().top) < 1')
  const [x,y,initialScroll] = await js(`(() => {
    const rect = document.querySelector('#tty canvas').getBoundingClientRect()
    return [rect.left+3,rect.top+7,scrollY]
  })()`)
  assert(initialScroll > 0)
  for (const [type,offset] of [['mousePressed',0],['mouseMoved',55],['mouseReleased',55]]) {
    await dom('Input.dispatchMouseEvent',{type,x:x+offset,y,button:'left',buttons:type==='mouseReleased'?0:1,clickCount:1})
    assert.equal(await js('scrollY'),initialScroll,'Terminal drag moved the page on '+type)
  }
  assert.match(await js('window.copied'),/^Type h/)
  console.log('Selecting prompt text preserved scroll position and copied the selection')
  await js('document.getElementById("copy").click()')
  await ready('document.getElementById("copy").textContent==="Copied"')
  assert.match(await js('window.copied'),/xattr-stream dump/)
  await js('history.back()')
  await ready('location.hash==="#cli"')
  await js('history.forward()')
  await ready('location.hash==="#demo"')
  for (const deviceScaleFactor of [1,1.25,2]) {
    await dom('Emulation.setDeviceMetricsOverride',{width:1360,height:900,deviceScaleFactor,mobile:false})
    await verifyRenderer(js)
  }
  await js('document.querySelector("#licenses summary").focus()')
  await press(dom,'Enter')
  await ready('document.getElementById("licenses").open')
  const {identifier}=await dom('Page.addScriptToEvaluateOnNewDocument',{source:'window.WebAssembly=undefined'})
  const reloaded=new Promise(resolve=>{onLoad=resolve})
  await dom('Page.reload')
  await reloaded
  await ready('document.querySelector("#message")?.textContent.includes("WebAssembly command unavailable")')
  assert.equal(await js('document.querySelector("#run").disabled && !document.querySelector("#fallback").hidden'),true)
  await dom('Page.removeScriptToEvaluateOnNewDocument',{identifier})
  assert.deepEqual(errors,[])
  const photo = 'data:image/svg+xml,'+encodeURIComponent(fs.readFileSync(new URL('./photo.svg',import.meta.url),'utf8').trim())
  for (const request of requests) {
    if (request===photo) continue
    if (request.startsWith("data:application/wasm;base64,AGFzbQ")) continue // embedded Ghostty
    const asset = new URL(request)
    assert.equal(asset.origin,new URL(url).origin)
    assert(['README.html','icon.png','icon.svg'].includes(asset.pathname.split('/').at(-1)),asset.pathname.slice(0,100))
  }
} finally {
  await send('Browser.close')
}
