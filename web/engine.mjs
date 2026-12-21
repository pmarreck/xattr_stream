// Effects for Elm. The tour always replays against fresh fixtures. The
// command prompt gets its own disposable source tree until the next reset.
export function engine(api, cli) {
  const run = (...args)=>invoke(cli,...args)
  let files
  return ({settings:{from,to,preserve,bytes},stage,args,stdin,reset})=>{
    const raw = sampleBytes(bytes)
    if (reset || !files) files = sampleTree(Tree,api,from,raw)
    const demo = transfer(Tree,api,from,to,raw,preserve,run)
    const messages = []
    for (let i=0;i<stage;i++) messages.push(demo.next())
    const name = os=>(os===2?'photo.jpg:':'')+api.native(os,apple)
    const restored = demo.target?.attributes('photo.jpg').get(api.native(to,'sample'))
    const info = {
      source:name(from), destination:name(to), original:hex(raw),
      encoded:api.encode(raw), restored:restored ? hex(restored) : '',
      archive:demo.archive, messages,
      inspection:(demo.inspection??[]).map(({path,key,value})=>({path,key,value}))
    }
    if (!args.length) return {info,status:0,stderr:'',stdout:''}
    const {stdout,stderr,status} = run(files,from,args,stdin)
    const output = new TextDecoder().decode(stdout)
    const binary = /[\x00-\x08\x0b-\x1f\x7f\ufffd]/.test(output)
    return {info,status,stderr,stdout:binary ? 'hex: '+hex(stdout) : output}
  }
}
