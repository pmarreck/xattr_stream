// Browser-side contract for Ghostty Web 0.4. Pass an opened terminal, a
// function advancing the injected clock, and a blank cell under its cursor.
export async function checkPulse(term, host, setTime) {
  const assert = (ok, message) => { if (!ok) throw Error(message) }
  const frame = () => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)))
  const renderer = term.renderer, canvas = renderer.getCanvas()
  const pixel = () => {
    const {width,height} = renderer.getMetrics()
    const {x,y} = term.wasmTerm.getCursor()
    return [...canvas.getContext('2d').getImageData(
      (x+.5)*width*canvas.width/canvas.clientWidth,
      (y+.5)*height*canvas.height/canvas.clientHeight,1,1
    ).data].slice(0,3)
  }
  const equals = (a,b) => a.every((v,i) => Math.abs(v-b[i]) <= 1)
  const sample = async time => { setTime(time); await frame(); return pixel() }
  const color = hex => {
    const ctx = document.createElement('canvas').getContext('2d')
    ctx.fillStyle = hex
    ctx.fillRect(0,0,1,1)
    return [...ctx.getImageData(0,0,1,1).data].slice(0,3)
  }
  const solid = color(renderer.theme.cursor), bare = color(renderer.theme.background)
  const half = solid.map((v,i) => (v+bare[i])/2)
  const keyboard = host.querySelector('textarea')
  for (const node of [host, keyboard, ...host.querySelectorAll('[contenteditable]')]) {
    assert(getComputedStyle(node).caretColor === 'rgba(0, 0, 0, 0)', 'visible browser caret')
  }
  assert(!term.options.cursorBlink && renderer.cursorBlinkInterval === undefined, 'native blink still active')
  host.blur()
  setTime(0)
  host.focus({preventScroll:true})
  const colors = []
  for (const [i,expected] of [solid,half,bare,half,solid].entries()) {
    const actual = await sample(250*i)
    colors.push(actual)
    assert(equals(actual,expected), 'cursor at '+250*i+'ms: '+actual+' expected '+expected+' at dpr '+renderer.devicePixelRatio+' cell '+term.wasmTerm.getLine(term.wasmTerm.getCursor().y)[term.wasmTerm.getCursor().x].codepoint+' canvas '+canvas.width+' '+canvas.clientWidth)
  }
  await sample(1500)
  host.blur()
  assert(equals(await sample(1500),solid) && equals(await sample(2000),solid),'blur did not restore block')
  keyboard.focus({preventScroll:true})
  assert(equals(await sample(2000),solid) && equals(await sample(2500),bare),'textarea focus')
  term.write('x')
  assert(equals(await sample(2500),solid),'movement failed to restart pulse')
  term.write('\x1b[?25l')
  assert(equals(await sample(2500),bare),'hidden cursor painted')
  term.write('\x1b[?25h')
  await frame()
  // The block must include the character being edited, even at full opacity.
  term.write('M\b')
  await frame()
  const {width,height,baseline} = renderer.getMetrics()
  const {x,y} = term.wasmTerm.getCursor()
  const scale = renderer.devicePixelRatio
  const glyph = document.createElement('canvas')
  glyph.width = Math.ceil(width*scale)
  glyph.height = Math.ceil(height*scale)
  const ctx = glyph.getContext('2d')
  const left = x*width*scale, top = y*height*scale
  ctx.setTransform(scale,0,0,scale,-left,-top)
  ctx.fillStyle = renderer.theme.cursor
  ctx.fillRect(x*width,y*height,width,height)
  ctx.font = renderer.fontSize+'px '+renderer.fontFamily
  ctx.fillStyle = renderer.theme.cursorAccent
  ctx.fillText('M',x*width,y*height+baseline)
  // Start with the actual bare cell. A scaled canvas can have fractional
  // cell edges, so sample the complete device-pixel rectangle around it.
  const dx = left-Math.floor(left), dy = top-Math.floor(top)
  const w = Math.ceil(dx+width*scale), h = Math.ceil(dy+height*scale)
  const readCell = () => canvas.getContext('2d').getImageData(Math.floor(left),Math.floor(top),w,h)
  const reference = document.createElement('canvas')
  reference.width=w
  reference.height=h
  const overlay = reference.getContext('2d')
  const draw = renderer.renderCursor
  let sampled = false
  renderer.renderCursor = function (...args) {
    // The outer pixels may include adjacent rows at fractional zoom.
    // Compare against the same bare frame, before Ghostty adds the block.
    overlay.putImageData(readCell(),0,0)
    overlay.drawImage(glyph,0,0,width*scale,height*scale,dx,dy,width*scale,height*scale)
    sampled = true
    return draw.apply(this,args)
  }
  try {
    await sample(3500)
  } finally {
    renderer.renderCursor = draw
  }
  assert(sampled,'no cursor pass for the edited glyph')
  const expected = overlay.getImageData(0,0,w,h).data
  const actual = readCell().data
  const ink = ctx.getImageData(0,0,glyph.width,glyph.height).data
  let visible = 0
  for (let p=0;p<ink.length;p+=4) {
    if (ink[p+3]===255 && !equals(ink.subarray(p,p+3),solid)) visible++
  }
  assert(visible>3,'reference glyph has no visible ink')
  for (let p=0;p<expected.length;p+=4) {
    assert(equals(expected.subarray(p,p+3),actual.subarray(p,p+3)), 'cursor glyph mismatch at pixel '+p/4+' DPR '+scale)
  }
  return colors
}
