# LineEditor v1

Use `LineEditor.elm` to edit a printable ASCII command at the insertion
point and submit the entire line. Copy the file and its MIT license from
a pinned revision into an Elm source directory. It needs only `elm/core`.
Keep a single `LineEditor.Editor` in your model.

```elm
editor =
    LineEditor.init { limit = 64, historyLimit = 10 }

( edited, submitted ) =
    LineEditor.feed "82 2\u{001B}[D8\u{000D}" editor

-- submitted == [ "82 82" ]
```

Pass key chunks to `feed` in order. It keeps unfinished CSI and SS3 sequences
between calls and coalesces CRLF. Left, Right, Home and End move the insertion
point. Backspace removes the previous character and Delete removes the next
one. Up and Down recall submitted lines and restore the original draft and
cursor. Empty lines are submitted but do not enter history. Use `init` to
discard the draft, history and partial sequences.

Route clipboard data separately to `LineEditor.paste text editor`. It ignores
control characters, line breaks and non-ASCII characters. Insertion stops at
the configured length without replacing any following characters. Keep the
source chunk bounded and send each input to the editor once.

Render `LineEditor.snapshot editor` as `{ text, cursor }`. Use
`LineEditor.position { columns = width, prefix = promptCells } editor` to get
`{ row, column }` relative to the prompt origin after an edit or resize.
Positions are zero-based. Count visible prompt cells, omitting escape codes.
A full row ends at column zero of the next row. The renderer handles selection.

From the repository root, `nix build .#elm-checks` runs formatting validation,
optimized compilation, the Elm tests and elm-review.

## Ghostty Web 0.4.0 renderer

Pin `ghostty.mjs` and the MIT license alongside your app. Supply your
own licensed Ghostty Web 0.4.0 runtime and call its `init()` once. The
adapter imports no project code. It uses the 0.4.0 renderer's private
cursor pass, so test a new Ghostty version before changing that pin.

```js
import {openGhostty, ghosttyFont} from './ghostty.mjs'

const term = new GhosttyWeb.Terminal({rows: 6, fontFamily: ghosttyFont})
const prompt = openGhostty(term, host, {
  rows: 6,
  label: 'Command',
  onData: chunk => app.ports.keys.send(chunk),
  onPaste: text => app.ports.paste.send(text),
  onFit: columns => app.ports.columns.send(columns)
})
app.ports.frame.subscribe(prompt.paint)
prompt.paint({output: ['Ready'], prefix: '> ', text: '82 2', cursor: 3})
// When the view unmounts
app.ports.frame.unsubscribe(prompt.paint)
prompt.dispose()
```

Give each instance a dedicated, empty mount with a CSS width and a visible
focus style. Discard the mount on disposal. The adapter observes resizing
and font loading. `fit()` returns the current column count. The default
range is 1 to 256 columns, configurable with `minCols` and `maxCols`.
Frames accept a plain printable ASCII prefix and line, up to 8192 cells
combined, a zero-based insertion index in the line and up to 256 plain
output strings of 8192 characters each. No ANSI escapes are interpreted
from the frame. The adapter keeps the cursor row visible when space runs
out. Forward bounded key chunks and paste separately to LineEditor.
For a real shell, forward its own data and use `term.write` directly.

Focus stays put unless `autoFocus: true` is set on a wide, fine-pointer
page without a fragment or another focused field. For an opened terminal
use `attachGhostty(term, host, options)` if you already handle both focus
attempts in `open`. Pass `editable: false` for inert output, skip the
editor and write bytes directly. Dispose releases the terminal as well as
the adapter. The cursor uses a 500 ms smooth fade in each direction.
Reduced motion or loss of focus leaves the block steady.

Use the local font stack exported as `ghosttyFont` and credit
[Berkeley Mono](https://usgraphics.com/products/berkeley-mono) by
U.S. Graphics Company. This project distributes no font files.

### Browser checks

The repository's `node web/browser.mjs` uses Chromium with the Pages
output from `nix build .#pages --out-link .nix-out/pages`. To reuse
`checkPulse` from `frames.mjs`, pass an opened instance, its mount and a
function that sets the milliseconds returned by the adapter's `now`
option. Start with a blank cell under the cursor and room to advance.
The check writes test text and verifies canvas pixels, native caret
colors, blur, focus, movement and the application's hidden cursor.
