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
    assert(equals(actual,expected), 'cursor at '+250*i+'ms: '+actual+' expected '+expected)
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
  const {width,height} = renderer.getMetrics()
  const {x,y} = term.wasmTerm.getCursor()
  const scale = canvas.width/canvas.clientWidth
  const cell = canvas.getContext('2d').getImageData(x*width*scale,y*height*scale,width*scale,height*scale)
  let ink = 0
  for (let p=0;p<cell.data.length;p+=4) {
    if (!equals(solid,cell.data.subarray(p,p+3))) ink++
  }
  assert(ink>3 && ink<cell.width*cell.height/2,'cursor glyph missing')
  return colors
}
