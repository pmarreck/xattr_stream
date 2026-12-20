module LineEditorTest exposing (suite)

import Expect
import LineEditor exposing (Editor)
import Test exposing (Test, describe, test)


new : Editor
new =
    LineEditor.init { limit = 64, historyLimit = 2 }


typeKeys : String -> Editor -> Editor
typeKeys keys editor =
    LineEditor.feed keys editor |> Tuple.first


submit : String -> List String
submit keys =
    LineEditor.feed keys new |> Tuple.second


suite : Test
suite =
    describe "Ghostty printable ASCII input"
        [ test "middle edits send the whole line" <|
            \_ ->
                submit "82 2\u{001B}[D8\u{000D}"
                    |> Expect.equal [ "82 82" ]
        , test "CSI, SS3, Home, End, Backspace and forward Delete" <|
            \_ ->
                submit "abcd\u{001B}OH\u{001B}[C\u{001B}[3~X\u{001B}[F\u{007F}Y\n"
                    |> Expect.equal [ "aXcY" ]
        , test "all two-chunk boundaries preserve the same edits and CRLF" <|
            \_ ->
                let
                    keys : String
                    keys =
                        "rn\u{001B}[Du\u{000D}\nabc\u{001B}[1~X\u{001B}[4~Z\n"

                    split : Int -> List String
                    split index =
                        let
                            ( editor, first ) =
                                LineEditor.feed (String.left index keys) new
                        in
                        first ++ Tuple.second (LineEditor.feed (String.dropLeft index keys) editor)
                in
                List.range 0 (String.length keys)
                    |> List.map split
                    |> Expect.equal (List.repeat (String.length keys + 1) [ "run", "XabcZ" ])
        , test "bounded paste neither submits nor overwrites the suffix" <|
            \_ ->
                LineEditor.init { limit = 5, historyLimit = 0 }
                    |> typeKeys "az\u{001B}[D"
                    |> LineEditor.paste "b\nc\u{000D}λdef"
                    |> LineEditor.snapshot
                    |> Expect.equal { text = "abcdz", cursor = 4 }
        , test "history caps old entries and restores the draft insertion point" <|
            \_ ->
                let
                    previous : Editor
                    previous =
                        typeKeys "one\ntwo\nthree\ndraft\u{001B}[D\u{001B}[A\u{001B}[A\u{001B}[A" new
                in
                [ LineEditor.snapshot previous
                , LineEditor.snapshot (typeKeys "\u{001B}[B\u{001B}[B" previous)
                ]
                    |> Expect.equal [ { text = "two", cursor = 3 }, { text = "draft", cursor = 4 } ]
        , test "editing history preserves the original submission" <|
            \_ ->
                submit "one\n\u{001B}[A!\n\u{001B}[A\u{001B}[A\n"
                    |> Expect.equal [ "one", "one!", "one" ]
        , test "wrap uses prompt cells and recomputes on resize" <|
            \_ ->
                let
                    editor : Editor
                    editor =
                        typeKeys "abcd\u{001B}[D" new
                in
                [ 9, 4, 100 ]
                    |> List.map (\columns -> LineEditor.position { columns = columns, prefix = 6 } editor)
                    |> Expect.equal [ { row = 1, column = 0 }, { row = 2, column = 1 }, { row = 0, column = 9 } ]
        , test "boundary edits never enter the prompt or exceed the line" <|
            \_ ->
                submit "\u{001B}[D\u{0008}ok\u{001B}[C\u{001B}[3~\n"
                    |> Expect.equal [ "ok" ]
        ]
