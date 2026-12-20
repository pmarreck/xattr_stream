import assert from 'node:assert/strict'
import fs from 'node:fs'
import {codec} from './codec.mjs'
import {Tree} from './tree.mjs'
import {transfer, apple, marker, sampleBytes} from './demo.mjs'

const api = await codec(fs.readFileSync('zig-out/bin/attributes.wasm'))
const all = Uint8Array.from({length: 256}, (_, i) => i)
assert.deepEqual(api.decode(api.encode(all)), all)
assert.equal(api.encode(sampleBytes('00 ff 41')), '·ŻA')
for (const input of ['0', 'xx', 'aa'.repeat(33), '']) assert.throws(() => sampleBytes(input))
for (const line of ['{}', '{"path":"../x"}', '{"path":"/x"}', '{"path":"a","xattrs":{"a:b":"v"}}']) {
  assert.throws(() => api.parse(line))
}
assert.throws(() => api.encode(new Uint8Array(8193)))
const keys = ['user.com.apple.metadata꞉kMDItemWhereFroms', apple, 'com.apple.metadata꞉kMDItemWhereFroms']
for (const from of keys.keys()) for (const to of keys.keys()) for (const preserve of [false, true]) {
  const tree = transfer(Tree, api, from, to, all, preserve)
  assert(tree.source.attributes('photo.jpg').has(keys[from]))
  tree.next()
  assert.equal(tree.archive.includes(marker), preserve)
  tree.next()
  assert.equal(tree.target.attributes('photo.jpg').size, 0)
  tree.next()
  tree.next()
  const attrs = tree.target.attributes('photo.jpg')
  assert(attrs.has(keys[to]))
  assert.equal(attrs.has(api.native(to, marker)), preserve)
  assert.deepEqual(attrs.get(api.native(to, 'sample')), all)
  assert.throws(() => tree.next())
}
console.log('Pages: all nine routes with both quarantine policies passed')
