// A disposable set of paths and native attributes. Values never alias a caller's buffer.
export class Tree {
  #files = new Map()
  constructor(paths) {
    for (const path of paths) this.#files.set(path, new Map())
  }
  paths() { return [...this.#files.keys()] }
  attributes(path) {
    const attrs = this.#files.get(path)
    if (!attrs) throw Error('Missing sample file')
    return attrs
  }
  set(path, name, bytes) { this.attributes(path).set(name, bytes.slice()) }
  copyWithoutMetadata() { return new Tree(this.paths()) }
}
