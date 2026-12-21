// A fresh instance per invocation. No preopened directories, environment,
// sockets or clock. The only shared state is the bounded in-memory tree.
export function invoke(module, tree, system, args, stdin) {
  const utf8 = new TextEncoder(), text = new TextDecoder('utf-8',{fatal:true})
  const argv = ['xattr-stream',...args].map(arg=>utf8.encode(arg+'\0'))
  const total = argv.reduce((n,a)=>n+a.length,0)
  const input = utf8.encode(stdin)
  if (args.length>64 || total>1024 || input.length>8192) throw Error('Input exceeds workspace limits.')
  const out = [null,new Uint8Array(65536),new Uint8Array(16384)]
  const lengths = [0,0,0]
  let memory, status = 0
  // Zero-length Zig slices may have an undefined address.
  const bytes = (p,n)=>new Uint8Array(memory.buffer,n===0 ? 0 : p,n)
  const word = p=>new DataView(memory.buffer,p,4).getUint32(0,true)
  const put = (p,v)=>new DataView(memory.buffer,p,4).setUint32(0,v,true)
  const name = (p,n)=>text.decode(bytes(p,n))
  const exit = Symbol('exit')
  const wasi_snapshot_preview1 = {
    args_sizes_get(n,size) { put(n,argv.length); put(size,total); return 0 },
    args_get(ptr,start) {
      for (const arg of argv) {
        put(ptr,start)
        bytes(start,arg.length).set(arg)
        ptr+=4
        start+=arg.length
      }
      return 0
    },
    environ_sizes_get(n,size) { put(n,0); put(size,0); return 0 },
    environ_get() { return 0 },
    fd_write(fd,iov,count,written) {
      if (fd!==1 && fd!==2) return 8
      const offset = lengths[fd]
      for (let i=0;i<count;i++,iov+=8) {
        const n = word(iov+4)
        if (lengths[fd]+n>out[fd].length) throw Error('Output exceeds workspace limits.')
        out[fd].set(bytes(word(iov),n),lengths[fd])
        lengths[fd]+=n
      }
      put(written,lengths[fd]-offset)
      return 0
    },
    fd_read(fd,iov,count,read) {
      if (fd!==0) return 8
      const offset = lengths[0]
      for (let i=0;i<count;i++,iov+=8) {
        const chunk = input.subarray(lengths[0],lengths[0]+word(iov+4))
        bytes(word(iov),chunk.length).set(chunk)
        lengths[0]+=chunk.length
      }
      put(read,lengths[0]-offset)
      return 0
    },
    fd_fdstat_get(fd,p) {
      if (fd>2) return 8
      bytes(p,24).fill(0)
      bytes(p,1)[0]=4 // regular byte streams, never TTYs
      return 0
    },
    fd_prestat_get:()=>8, fd_prestat_dir_name:()=>8, fd_close:()=>8,
    fd_fdstat_set_flags:()=>76, fd_seek:()=>70, path_open:()=>76, path_filestat_get:()=>76,
    proc_exit(code) { status=code; throw exit }
  }
  const workspace = {
    system_id:()=>system,
    attribute(op,path,n,key,m,p,len) {
      const file = name(path,n).replace(/^\.\//,'')
      if (!tree.paths().includes(file)) return -2
      const attrs = tree.attributes(file), k = name(key,m)
      if (op===2) {
        if (len>8192 || (attrs.size>=32 && !attrs.has(k))) return -4
        tree.set(file,k,bytes(p,len))
        return 0
      }
      if (op===3) return attrs.delete(k) ? 0 : -1
      const value = op>=4 ? utf8.encode(Array.from(attrs.keys(),s=>s+'\0').join('')) : attrs.get(k)
      if (!value) return -1
      if (op===1 || op===5) {
        if (value.length>len) return -3
        bytes(p,len).set(value)
      }
      return value.length
    }
  }
  const instance = new WebAssembly.Instance(module,{workspace,wasi_snapshot_preview1})
  memory = instance.exports.memory
  try { instance.exports._start() }
  catch (e) { if (e!==exit) throw e }
  const stdout = out[1].slice(0,lengths[1])
  const stderr = new TextDecoder().decode(out[2].subarray(0,lengths[2]))
  return {stdout,stderr,status}
}
