export const systems = ['Linux', 'macOS', 'Windows']
export const apple = 'com.apple.metadata:kMDItemWhereFroms'
export const marker = 'com.apple.quarantine'
export const hex = bytes => Array.from(bytes, b => b.toString(16).padStart(2, '0')).join(' ')

export function sampleBytes(value) {
  const digits = value.replaceAll(' ', '')
  if (!/^(?:[\da-f]{2}){1,32}$/i.test(digits)) throw Error('Enter 1–32 hex byte pairs, like 00 ff 41.')
  return Uint8Array.from(digits.match(/../g), b => parseInt(b, 16))
}

// Simulate copying a small tree between filesystems. Native name conversion,
// marker classification, byte encoding and JSONL parsing all run in WASM.
export function transfer(Tree, api, from, to, bytes, preserve) {
  const source = new Tree(['photo.jpg', 'album/notes.txt'])
  const utf8 = s => new TextEncoder().encode(s)
  source.set('photo.jpg', api.native(from, 'sample'), bytes)
  source.set('photo.jpg', api.native(from, apple), utf8('example.org'))
  source.set('photo.jpg', api.native(from, marker), utf8('0081;12345678;Demo;'))
  source.set('album/notes.txt', api.native(from, 'author'), utf8('Sam'))
  let stage = 0, archive = '', target, inspection
  function dump() {
    const lines = []
    for (const path of source.paths()) {
      const attrs = []
      for (const [name, value] of source.attributes(path)) {
        if (!preserve && api.quarantine(from, name)) continue
        attrs.push([api.logical(from, name), api.encode(value)])
      }
      attrs.sort(([a], [b]) => a < b ? -1 : a > b ? 1 : 0)
      if (attrs.length) lines.push(JSON.stringify({path, xattrs: Object.fromEntries(attrs)}))
    }
    archive = lines.join('\n')
    return lines.length + ' records in attrs.jsonl'
  }
  function move() {
    target = source.copyWithoutMetadata()
    return '2 files copied without metadata'
  }
  function restore() {
    let count = 0
    for (const line of archive.split('\n')) {
      const {path, entries} = api.parse(line)
      for (const [key, value] of entries) {
        const name = api.native(to, key)
        if (!preserve && api.quarantine(to, name)) target.attributes(path).delete(name)
        else {
          target.set(path, name, api.decode(value))
          count++
        }
      }
    }
    return count + ' attributes restored'
  }
  function inspect() {
    const rows = []
    for (const path of target.paths()) {
      for (const [name, value] of target.attributes(path)) {
        const key = api.logical(to, name)
        const original = source.attributes(path).get(api.native(from, key))
        if (!original || hex(original) !== hex(value)) throw Error('Byte mismatch')
        rows.push({path, key, name, value: hex(value)})
      }
    }
    if (rows.length !== (preserve ? 4 : 3)) throw Error('Unexpected attribute count')
    inspection = rows
    return 'Verified ' + rows.length + ' attributes byte for byte'
  }
  const steps = [dump, move, restore, inspect]
  return {
    source,
    get archive() { return archive },
    get target() { return target },
    get inspection() { return inspection },
    get stage() { return stage },
    next() {
      if (stage === steps.length) throw Error('Reset to try another transfer.')
      const result = steps[stage]()
      stage++
      return result
    }
  }
}
