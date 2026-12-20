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
