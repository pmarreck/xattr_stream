import {invoke} from './cli.mjs'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import {codec} from './codec.mjs'
import {Tree} from './tree.mjs'
import {transfer, apple, marker, sampleBytes} from './demo.mjs'

const cli = await WebAssembly.compile(fs.readFileSync('zig-out/bin/cli.wasm'))
const run = (...args)=>invoke(cli,...args)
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
  const tree = transfer(Tree, api, from, to, all, preserve, run)
  assert(tree.source.attributes('photo.jpg').has(keys[from]))
  tree.next()
  for (const line of tree.archive.split('\n')) assert(api.parse(line).entries.length)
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

const custom = new Tree(['photo.jpg'])
const cmd = (args,stdin='')=>run(custom,0,args.split(' '),stdin)
const show = r=>new TextDecoder().decode(r.stdout)
assert.equal(cmd('put photo.jpg empty').status,0)
assert.deepEqual(cmd('get photo.jpg empty'),{stdout:new Uint8Array(),stderr:'',status:0})
assert.equal(cmd('del photo.jpg empty').status,0)
assert.throws(()=>cmd('put photo.jpg big','a'.repeat(8193)),/limits/)
assert.equal(cmd('get photo.jpg big').status,4)
assert.equal(cmd('put photo.jpg title','winter sky').status,0)
assert.equal(show(cmd('get photo.jpg title')),'winter sky')
assert.equal(cmd('load','bad JSON').status,1)
assert.equal(cmd('get --badflag photo.jpg title').status,2)
assert.equal(show(cmd('len photo.jpg title')),'10\n')
assert.equal(cmd('get /etc/passwd title').status,7)
assert.equal(cmd('del photo.jpg title').status,0)
assert.equal(cmd('get photo.jpg title').status,4)
console.log('CLI arguments, stdin, binary-safe output, diagnostics and recovery passed')
