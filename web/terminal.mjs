// One bounded line of ASCII commands. No command ever leaves the page.
export async function terminal(element, execute) {
  await GhosttyWeb.init()
  const term = new GhosttyWeb.Terminal({
    cols: 36, rows: 6, fontSize: 14, scrollback: 60, fontFamily: '"Berkeley Mono",monospace',
    theme: {background:'#132738', foreground:'#ffffff', yellow:'#ffe50a', cursor:'#f0cc09'}
  })
  // Ghostty 0.4 calls focus() during open, including a second, deferred focus.
  // Suppress both while mounting so a phone won't open its on-screen keyboard.
  const focus = term.focus
  term.focus = () => {}
  try { term.open(element) } finally { term.focus = focus }
  // Ghostty accepts input on both the editable host and its keyboard textarea.
  const syncCursor = () => {
    term.options.cursorBlink = document.hasFocus() && element.matches(':focus-within')
  }
  element.addEventListener('focusin', syncCursor)
  element.addEventListener('focusout', syncCursor)
  window.addEventListener('focus', syncCursor)
  window.addEventListener('blur', syncCursor)
  syncCursor()
  const fit = () => term.resize(Math.max(20, Math.min(88, Math.floor(element.clientWidth / 9))), 6)
  fit()
  new ResizeObserver(fit).observe(element)
  let line = ''
  const prompt = () => term.write('\x1b[33mdemo> \x1b[0m')
  function submit(command, echo = true) {
    line = ''
    if (echo) term.write('\r\x1b[2Kdemo> ' + command)
    term.writeln('')
    const result = execute(command)
    if (command === 'reset') term.write('\x1b[3J\x1b[2J\x1b[H')
    term.writeln(result.replaceAll('\n', '\r\n'))
    prompt()
  }
  term.onData(data => {
    if (data.startsWith('\x1b')) return
    for (const c of data.slice(0, 100)) {
      if (c === '\r' || c === '\n') { submit(line.trim(), false); break }
      if (c === '\x7f' || c === '\b') {
        if (line) { line = line.slice(0,-1); term.write('\b \b') }
      } else if (/^[a-z ]$/i.test(c) && line.length < Math.min(14, term.cols-7)) {
        line += c
        term.write(c)
      }
    }
  })
  term.writeln('Type help or run.')
  prompt()
  const input = element.querySelector('textarea')
  input?.setAttribute('aria-label','Demo command. Type help for commands.')
  element.setAttribute('aria-label','Demo command. Type help for commands.')
  if (innerWidth > 900 && !matchMedia('(pointer: coarse)').matches &&
      (!location.hash || location.hash === '#demo') && document.activeElement === document.body) {
    element.focus({preventScroll:true})
  }
  return submit
}
