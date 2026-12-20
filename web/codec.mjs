// The adapter owns scratch memory. Copy every result before the next call.
export async function codec(wasm) {
  const utf8 = new TextEncoder(), text = new TextDecoder('utf-8', {fatal: true})
  let fields
  const read = (p, n) => new Uint8Array(api.memory.buffer, p, n)
  const {instance} = await WebAssembly.instantiate(wasm, {demo: {
    field(k, n, v, m) {
      fields.push([text.decode(read(k, n)), text.decode(read(v, m))])
    }
  }})
  const api = instance.exports
  function call(method, input, ...args) {
    const bytes = typeof input === 'string' ? utf8.encode(input) : input
    if (bytes.length > api.capacity()) throw Error('Sample exceeds the input limit')
    read(api.source(), bytes.length).set(bytes)
    const n = api[method](...args, bytes.length)
    if (n < 0) throw Error('Invalid ' + method + ' input')
    return n
  }
  function string(method, ...args) {
    return text.decode(read(api.result(), call(method, ...args)))
  }
  return {
    encode: bytes => string('encode', bytes),
    decode: value => read(api.result(), call('decode', value)).slice(),
    native: (os, key) => string('native', key, os),
    logical: (os, key) => string('logical', key, os),
    quarantine: (os, key) => Boolean(call('quarantine', key, os)),
    parse(line) {
      fields = []
      call('parse', line)
      const [, path] = fields.shift()
      return {path, entries: fields}
    }
  }
}
