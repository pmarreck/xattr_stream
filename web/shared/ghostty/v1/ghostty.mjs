// MIT. Adapter for ghostty-web 0.4.0. The caller owns the line, cursor,
// history, output and command interpretation. The host must be dedicated.
export const ghosttyFont = '"Berkeley Mono", ui-monospace, monospace'

export function openGhostty(term, host, options = {}) {
  // open() calls focus(), which also schedules another focus on the next task.
  const focus = term.focus
  const attrs = ['tabindex','contenteditable','role','aria-label','aria-multiline']
    .map(name => [name,host.getAttribute(name)])
  term.options.fontFamily = ghosttyFont
  term.options.cursorBlink = false
  term.options.cursorStyle = 'block'
  term.focus = () => {}
  try { term.open(host) } finally { term.focus = focus }
  const adapter = mountGhostty(term,host,options,true)
  let disposed = false
  return {...adapter,dispose() {
    if (disposed) return
    disposed = true
    adapter.dispose()
    for (const [name,value] of attrs) {
      if (value===null) host.removeAttribute(name)
      else host.setAttribute(name,value)
    }
  }}
}

// Ghostty 0.4 exposes a canvas pass that paints the block after painting
// the row. Keep that single pass. Ghostty owns the animation loop.
function cursorPass(term, host, editable, now, signal) {
  const r = term.renderer, draw = r.renderCursor, render = r.render
  if (!draw || !render || !r.renderCellText || !r.getMetrics) throw Error('Expected ghostty-web 0.4.0')
  term.options.cursorBlink = false
  r.setCursorBlink(false)
  term.options.cursorStyle = 'block'
  const media = matchMedia('(prefers-reduced-motion: reduce)')
  let running = false, redraw = true, start = now(), lastX, lastY, lastVisible
  function sync() {
    const active = editable && !media.matches && !document.hidden && document.hasFocus() &&
      host.contains(document.activeElement)
    if (active && !running) start = now()
    redraw = true
    running = active
  }
  for (const [node, event] of [[host,'focusin'],[host,'focusout'],[window,'focus'],
      [window,'blur'],[document,'visibilitychange'],[media,'change']]) {
    node.addEventListener(event, sync, {signal})
  }
  sync()
  const cell = document.createElement('canvas')
  const layer = Object.create(r)
  layer.ctx = cell.getContext('2d')
  layer.rgbToCSS = () => r.theme.cursorAccent
  r.render = function (...args) {
    // Repaint the bare row even when only opacity or visibility changed.
    // This internal dirty-row flag is synchronous, no interval is installed.
    const visible = args[0].getCursor().visible
    this.cursorBlink = (running && visible) || redraw || lastVisible!==visible
    lastVisible = visible
    redraw = false
    try { return render.apply(this,args) } finally { this.cursorBlink = false }
  }
  r.renderCursor = function (x,y) {
    if (!editable || this.isInSelection(x,y)) return
    const time = now()
    if (lastX !== x || lastY !== y) {
      lastX = x
      lastY = y
      start = time
    }
    const u = running ? Math.abs(1 - (Math.max(0,time-start) % 1000)/500) : 1
    if (u === 0) return
    const {width,height} = this.metrics, scale = this.devicePixelRatio
    const px = x*width, py = y*height
    if (cell.width !== Math.ceil(width*scale) || cell.height !== Math.ceil(height*scale)) {
      cell.width = Math.ceil(width*scale)
      cell.height = Math.ceil(height*scale)
    }
    // Blend a complete cursor cell (including its inverted glyph) over the
    // bare one, leaving other glyphs and the rest of the canvas untouched.
    const ctx = layer.ctx
    ctx.resetTransform()
    ctx.clearRect(0,0,cell.width,cell.height)
    ctx.setTransform(scale,0,0,scale,-px*scale,-py*scale)
    ctx.globalAlpha = 1
    draw.call(layer,x,y)
    const glyph = this.currentBuffer.getLine(y)?.[x]
    if (glyph && glyph.codepoint > 32) {
      this.renderCellText.call(layer,glyph,x,y)
    }
    this.ctx.save()
    this.ctx.globalAlpha = u*u*(3-2*u)
    this.ctx.drawImage(cell,0,0,width*scale,height*scale,px,py,width,height)
    this.ctx.restore()
  }
  return () => { r.renderCursor = draw; r.render = render }
}

function bounded(value, fallback) {
  if (value === undefined) return fallback
  if (!Number.isSafeInteger(value) || value < 1 || value > 1024) throw RangeError('Invalid terminal dimension')
  return value
}

// Position explicitly so editing at an exact right margin also moves to
// column zero on the following row. Never emit a control from user text.
function promptGrid({output=[],prefix,text,cursor},cols,rows) {
  if (!Array.isArray(output) || output.length>256 || !output.every(s=>typeof s==='string' && s.length<=8192) ||
      typeof prefix!=='string' || typeof text!=='string' || prefix.length+text.length>8192 ||
      /[^ -~]/.test(prefix+text) || !Number.isInteger(cursor) || cursor<0 || cursor>text.length) {
    throw TypeError('Invalid terminal frame')
  }
  const input = prefix+text, index = prefix.length+cursor
  const row = Math.floor(index/cols), count = 1+Math.floor(input.length/cols)
  const first = Math.max(0,Math.min(row, count-rows))
  const available = Math.max(0,rows-count)
  const lines = []
  for (const str of output.slice(-available || output.length)) {
    const plain = str.replace(/[\x00-\x1f\x7f-\x9f]/g,' ')
    for (let i=0;i<Math.max(1,plain.length);i+=cols) lines.push(plain.slice(i,i+cols))
  }
  const visible = available ? lines.slice(-available) : []
  const y = visible.length+row-first
  for (let line=first;line<Math.min(count,first+rows);line++) {
    const offset = line*cols, end = offset+cols
    const left = prefix.slice(offset,end)
    const right = input.slice(Math.max(offset,prefix.length),end)
    visible.push((left ? '\x1b[33m'+left+'\x1b[0m' : '')+right)
  }
  return '\x1b[2J\x1b[H'+visible.join('\r\n')+'\x1b['+(y+1)+';'+(index%cols+1)+'H'
}

export function attachGhostty(term,host,options={}) {
  return mountGhostty(term,host,options,false)
}

function mountGhostty(term,host,options,fresh) {
  const {editable=true,onData,onPaste,onFit,autoFocus=false,now=()=>performance.now()} = options
  const rows = bounded(options.rows,term.rows)
  const min = bounded(options.minCols,1), max = bounded(options.maxCols,256)
  if (min>max) throw RangeError('Invalid terminal width range')
  const controller = new AbortController(), {signal} = controller
  term.options.fontFamily = ghosttyFont
  const stop = cursorPass(term,host,editable,now,signal)
  const input = host.querySelector('textarea')
  const initial = {label:host.getAttribute("aria-label"),position:host.style.position,caret:host.style.caretColor,inert:host.inert}
  if (getComputedStyle(host).position === 'static') host.style.position = 'relative'
  for (const node of [host,...host.querySelectorAll('[contenteditable],textarea')]) {
    node.style.caretColor = 'transparent'
  }
  if (options.label) {
    host.setAttribute('aria-label',options.label)
    input?.setAttribute('aria-label',options.label)
  }
  if (!editable) {
    host.inert = true
    term.options.disableStdin = true
    term.write('\x1b[?25l')
  }
  const keys = editable && onData ? term.onData(onData) : null
  if (editable && onPaste) {
    host.addEventListener('paste',event=>{
      event.preventDefault()
      event.stopImmediatePropagation()
      onPaste(event.clipboardData?.getData('text/plain') ?? '')
    },{capture:true,signal})
  }
  let frame, lastWidth
  function paint(value) {
    if (signal.aborted || !editable) return
    const grid = promptGrid(value,term.cols,rows)
    frame = value
    term.write(grid)
  }
  function fit() {
    if (signal.aborted) return term.cols
    const width = term.renderer.getMetrics().width
    const cols = host.clientWidth
      ? Math.max(min, Math.min(max, Math.floor(host.clientWidth/width)))
      : term.cols
    if (term.cols!==cols || term.rows!==rows) term.resize(cols,rows)
    // Ghostty 0.4.0 can reuse cells from a disposed instance, including
    // on the initial resize. Clear before callers write, even on a hidden
    // mount, and never clear an attached live session.
    if (fresh) {
      term.write('\x1b[3J\x1b[2J\x1b[H')
      fresh = false
    }
    if (!host.clientWidth) return cols
    if (lastWidth!==cols) {
      lastWidth = cols
      if (frame) paint(frame)
      onFit?.(cols)
    }
    return cols
  }
  const observer = new ResizeObserver(fit)
  observer.observe(host)
  fit()
  function fontLoaded() {
    if (signal.aborted) return
    const r = term.renderer
    r.setFontFamily(ghosttyFont)
    fit()
    r.resize(term.cols,term.rows)
    r.render(term.wasmTerm,true,term.viewportY,term)
  }
  document.fonts?.ready.then(fontLoaded)
  document.fonts?.addEventListener('loadingdone',fontLoaded,{signal})
  if (editable && autoFocus && !location.hash && innerWidth>900 &&
      !matchMedia('(pointer: coarse)').matches && document.activeElement===document.body) {
    host.focus({preventScroll:true})
  }
  function dispose() {
    if (signal.aborted) return
    controller.abort()
    observer.disconnect()
    keys?.dispose()
    stop()
    term.dispose()
    host.replaceChildren()
    host.style.position = initial.position
    host.style.caretColor = initial.caret
    host.inert = initial.inert
    if (initial.label===null) host.removeAttribute("aria-label")
    else host.setAttribute("aria-label",initial.label)
  }
  return {fit,paint,dispose}
}
