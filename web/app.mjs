const app = Elm.Main.init({node:document.getElementById('app')})
const unpack = data=>Uint8Array.from(atob(data), c=>c.charCodeAt(0))
let ready
app.ports.execute.subscribe(async request=>{
  const {id} = request
  if (!globalThis.WebAssembly) {
    app.ports.reply.send({id,error:"WebAssembly command unavailable. Use the shell example above."})
    return
  }
  try {
    ready ??= Promise.all([
      codec(unpack('@@WASM@@')), WebAssembly.compile(unpack('@@CLI@@'))
    ]).then(([api,cli])=>engine(api,cli))
    const {info,status,stderr,stdout} = (await ready)(request)
    app.ports.reply.send({id,info,status,stderr,stdout})
  } catch (error) {
    if (error instanceof WebAssembly.CompileError) ready = undefined
    app.ports.reply.send({id,error:'WebAssembly command unavailable. '+error.message})
  }
})
app.ports.copyExample.subscribe(async ()=>{
  try {
    await navigator.clipboard.writeText(document.querySelector('#example').textContent.split('\n#')[0])
    app.ports.copied.send(true)
  } catch { app.ports.copied.send(false) }
})
