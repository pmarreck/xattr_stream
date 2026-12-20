// One bounded line of ASCII commands. No command ever leaves the page.
export async function terminal(element, execute) {
  await GhosttyWeb.init()
  const term = new GhosttyWeb.Terminal({
    cols: 36, rows: 6, fontSize: 14, scrollback: 60, fontFamily: ghosttyFont,
    theme: {background:'#132738', foreground:'#ffffff', yellow:'#ffe50a', cursor:'#f0cc09'}
  })
  const adapter = openGhostty(term, element, {
    rows:6, minCols:20, maxCols:88, autoFocus:true,
    label:'Demo command. Type help for commands.'
  })
  window.addEventListener('pagehide',event => {
    if (!event.persisted) adapter.dispose()
  })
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
  return submit
}
