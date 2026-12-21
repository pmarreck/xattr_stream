// The custom element owns only the Ghostty mount. Elm owns the surrounding
// DOM, the prompt's contents and every command transition.
class Prompt extends HTMLElement {
  #terminal
  #frame
  #lifetime

  set frame(value) {
    if (JSON.stringify(value)===JSON.stringify(this.#frame)) return
    this.#frame = value
    this.#terminal?.paint(value)
  }

  async connectedCallback() {
    const lifetime = this.#lifetime = new AbortController()
    const send = (type,detail)=>this.dispatchEvent(new CustomEvent(type,{detail}))
    try {
      // Elm must finish its initial mount before receiving any synchronous failure.
      await Promise.resolve()
      if (lifetime.signal.aborted) return
      if (!globalThis.WebAssembly) throw Error("WebAssembly unavailable")
      await GhosttyWeb.init()
      if (lifetime.signal.aborted) return
      const host = document.createElement('div')
      host.id = 'tty'
      this.replaceChildren(host)
      const term = new GhosttyWeb.Terminal({
        cols:36, rows:6, fontSize:14, scrollback:60, fontFamily:ghosttyFont,
        theme:{background:'#132738',foreground:'#ffffff',yellow:'#ffe50a',cursor:'#f0cc09'}
      })
      this.#terminal = openGhostty(term,host,{
        autoFocus:true,rows:6,label:'Demo command. Type help for commands.',
        onData:chunk=>send('keys',chunk.slice(0,1024)),
        onPaste:chunk=>send('insert',chunk.slice(0,1024))
      })
      this.#terminal.paint(this.#frame)
    } catch {
      if (!lifetime.signal.aborted) send('unavailable','Ghostty unavailable. Use the argument field above.')
    }
  }

  disconnectedCallback() {
    this.#lifetime?.abort()
    this.#terminal?.dispose()
    this.#terminal = null
  }
}

customElements.define('xs-prompt',Prompt)
