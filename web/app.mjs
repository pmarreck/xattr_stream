const q = sel => document.querySelector(sel)
const commands = ['dump','move','restore','inspect']
const from = q('#from'), to = q('#to'), bytes = q('#bytes'), keep = q('#keep')
const next = q('#next'), run = q('#run')
let api, demo

function describe(os, path, key) {
  const name = api.native(os, key)
  return os === 2 ? path + ':' + name : name
}

function render(message) {
  const stage = demo?.stage ?? 0
  const a = +from.value, b = +to.value
  q('#origin').textContent = systems[a]
  q('#arrival').textContent = systems[b]
  q('#packet').style.opacity = stage ? 1 : .48
  q('#dest').style.opacity = stage >= 2 ? 1 : .34
  q('#step').textContent = stage + ' / 4'
  document.querySelectorAll('.track span').forEach((span,i) => span.classList.toggle('done',i < stage))
  next.disabled = run.disabled = !demo || stage === 4
  next.textContent = stage === 4 ? 'Complete ✓' : (stage+1) + '. ' + ['Dump','Move','Restore','Inspect'][stage] + ' →'
  q('#message').textContent = message
  q('#json').textContent = demo?.archive || 'Run Dump to see the JSON Lines records.'
  const panel = q('#data')
  panel.replaceChildren()
  if (!demo) return
  const dl = document.createElement('dl')
  const row = (title,value) => {
    const dt = document.createElement('dt'), dd = document.createElement('dd')
    dt.textContent = title
    dd.textContent = value
    dl.append(dt,dd)
  }
  const original = demo.source.attributes('photo.jpg').get(api.native(a,'sample'))
  const restored = demo.target?.attributes('photo.jpg').get(api.native(b,'sample'))
  row('photo.jpg · source key', describe(a,'photo.jpg',apple))
  row('Destination key' + (stage < 3 ? ' (preview)' : ''), describe(b,'photo.jpg',apple))
  row('Quarantine', keep.checked ? 'Preserved on dump and restore' : 'Omitted from dump')
  row('sample · input → printable-binary → output',hex(original)+' → '+api.encode(original)+' → '+(restored ? hex(restored) : '…'))
  panel.append(dl)
  if (demo.inspection) {
    const result = document.createElement('pre')
    result.textContent = demo.inspection.map(r => r.path+' / '+r.key+'\n'+r.value).join('\n')
    panel.append(result)
  }
}

function start() {
  q('#archive').open = false
  try {
    demo = transfer(Tree,api,+from.value,+to.value,sampleBytes(bytes.value),keep.checked)
    render('Two sample files. Start with Dump.')
  } catch (e) { demo = null; render(e.message) }
}

function execute(command) {
  command = command.toLowerCase()
  if (command === 'help') return 'dump → move → restore → inspect\nrun = finish all steps · reset = restart'
  if (command === 'reset') {
    from.value = '1'; to.value = '0'; bytes.value = bytes.defaultValue; keep.checked = false
    start()
    return 'Reset to macOS → Linux.'
  }
  if (!demo) return q('#message').textContent
  if (demo.stage === 4) return 'Type reset to start over.'
  if (command !== 'run' && command !== commands[demo.stage]) return 'Next: ' + commands[demo.stage] + '. Type help for commands.'
  const log = []
  try {
    do { log.push(demo.next()) } while (command === 'run' && demo.stage < 4)
    render(log.at(-1))
    q('#archive').open = demo.stage === 1
    return log.join('\n')
  } catch (e) { demo = null; render(e.message); return e.message }
}

async function boot() {
  const copy = q('#copy')
  copy.hidden = !navigator.clipboard
  copy.onclick = async () => {
    try {
      await navigator.clipboard.writeText(q('#example').textContent.split('\n#')[0])
      copy.textContent = 'Copied'
    } catch { copy.textContent = 'Select text to copy' }
  }
  api = await codec(Uint8Array.from(atob('@@WASM@@'), c => c.charCodeAt(0)))
  for (const select of [from,to]) systems.forEach((s,i) => select.add(new Option(s,i)))
  q('#live').hidden = false
  q('#fallback').hidden = true
  execute('reset')
  let submit = execute
  next.onclick = () => submit(commands[demo.stage])
  run.onclick = () => submit('run')
  q('#reset').onclick = () => submit('reset')
  for (const elt of [from,to,bytes,keep]) elt.oninput = start
  q('#state').textContent = '● Local WASM'
  try { submit = await terminal(q('#tty'),execute) }
  catch { q('#terminal').hidden = true }
}
window.runtime = boot().catch(() => {
  q('#live').hidden = true
  q('#fallback').hidden = false
  q('#state').textContent = 'Static example'
})
