module LineEditor exposing (Editor, init, feed, paste, snapshot, position)

{-| Bounded single-line editing for printable ASCII terminals. No DOM, ports,
terminal rendering or product-specific command processing.

@docs Editor, init, feed, paste, snapshot, position

-}


type alias Line =
    { text : String, cursor : Int }


type Parser
    = Plain
    | AfterCr
    | Escape
    | Control String
    | SkipControl


type alias State =
    { line : Line
    , limit : Int
    , historyLimit : Int
    , saved : List Line
    , draft : Line
    , depth : Int
    , parser : Parser
    }


{-| Keeps a line, its insertion point, history and a partial escape sequence.
-}
type Editor
    = Editor State


empty : Line
empty =
    { text = "", cursor = 0 }


{-| Initialize or reset. A zero history limit disables history.
-}
init : { limit : Int, historyLimit : Int } -> Editor
init config =
    Editor
        { line = empty
        , limit = max 0 config.limit
        , historyLimit = max 0 config.historyLimit
        , saved = []
        , draft = empty
        , depth = 0
        , parser = Plain
        }


{-| The cursor is a zero-based insertion index in the input, excluding the prompt.
-}
snapshot : Editor -> { text : String, cursor : Int }
snapshot (Editor state) =
    state.line


{-| Zero-based coordinates relative to the prompt origin. Pass visible prompt
cells and the current column count, including after a resize.
-}
position : { columns : Int, prefix : Int } -> Editor -> { row : Int, column : Int }
position layout (Editor state) =
    let
        columns : Int
        columns =
            max 1 layout.columns

        offset : Int
        offset =
            max 0 layout.prefix + state.line.cursor
    in
    { row = offset // columns, column = modBy columns offset }


printable : Char -> Bool
printable char =
    char >= ' ' && char <= '~'


insert : String -> Line -> Line
insert text line =
    { text = String.left line.cursor line.text ++ text ++ String.dropLeft line.cursor line.text
    , cursor = line.cursor + String.length text
    }


{-| Insert printable text up to capacity. Pasted newlines cannot submit.
-}
paste : String -> Editor -> Editor
paste text (Editor state) =
    let
        available : Int
        available =
            state.limit - String.length state.line.text
    in
    Editor { state | line = insert (String.left available (String.filter printable text)) state.line, parser = Plain }


move : Int -> Line -> Line
move index line =
    { line | cursor = clamp 0 (String.length line.text) index }


erase : Int -> Line -> Line
erase index line =
    if index < 0 || index >= String.length line.text then
        line

    else
        { text = String.left index line.text ++ String.dropLeft (index + 1) line.text
        , cursor = index
        }


history : Int -> State -> State
history delta state =
    let
        depth : Int
        depth =
            state.depth + delta
    in
    if depth < 0 then
        state

    else if depth == 0 then
        { state | line = state.draft, depth = 0 }

    else
        case List.drop (depth - 1) state.saved of
            [] ->
                state

            line :: _ ->
                let
                    draft : Line
                    draft =
                        if state.depth == 0 then
                            state.line

                        else
                            state.draft
                in
                { state | line = line, draft = draft, depth = depth }


control : String -> State -> State
control code state =
    let
        line : Line
        line =
            state.line
    in
    case code of
        "A" ->
            history 1 state

        "B" ->
            history -1 state

        "C" ->
            { state | line = move (line.cursor + 1) line }

        "D" ->
            { state | line = move (line.cursor - 1) line }

        "3~" ->
            { state | line = erase line.cursor line }

        _ ->
            if List.member code [ "H", "1~", "7~" ] then
                { state | line = move 0 line }

            else if List.member code [ "F", "4~", "8~" ] then
                { state | line = move (String.length line.text) line }

            else
                state


type alias Batch =
    ( State, List String )


submit : Char -> State -> List String -> Batch
submit char state lines =
    let
        text : String
        text =
            state.line.text

        saved : List Line
        saved =
            if String.isEmpty text then
                state.saved

            else
                { text = text, cursor = String.length text } :: state.saved

        next : Parser
        next =
            if char == '\u{000D}' then
                AfterCr

            else
                Plain
    in
    ( { state | line = empty, saved = List.take state.historyLimit saved, draft = empty, depth = 0, parser = next }
    , text :: lines
    )


normal : Char -> State -> List String -> Batch
normal char state lines =
    if char == '\u{000D}' || char == '\n' then
        submit char state lines

    else if char == '\u{007F}' || char == '\u{0008}' then
        ( { state | line = erase (state.line.cursor - 1) state.line }, lines )

    else if printable char && String.length state.line.text < state.limit then
        ( { state | line = insert (String.fromChar char) state.line }, lines )

    else
        ( state, lines )


step : Char -> Batch -> Batch
step char ( state, lines ) =
    if char == '\u{001B}' then
        ( { state | parser = Escape }, lines )

    else
        case state.parser of
            Plain ->
                normal char state lines

            AfterCr ->
                if char == '\n' then
                    ( { state | parser = Plain }, lines )

                else
                    normal char { state | parser = Plain } lines

            Escape ->
                if char == '[' || char == 'O' then
                    ( { state | parser = Control "" }, lines )

                else
                    ( { state | parser = Plain }, lines )

            Control pending ->
                if char >= '@' && char <= '~' then
                    ( control (pending ++ String.fromChar char) { state | parser = Plain }, lines )

                else if String.length pending < 8 then
                    ( { state | parser = Control (pending ++ String.fromChar char) }, lines )

                else
                    ( { state | parser = SkipControl }, lines )

            SkipControl ->
                if char >= '@' && char <= '~' then
                    ( { state | parser = Plain }, lines )

                else
                    ( state, lines )


{-| Feed a raw key chunk. Returns every submitted line in order, without trimming.
Use paste instead for clipboard text.
-}
feed : String -> Editor -> ( Editor, List String )
feed chunk (Editor state) =
    let
        ( next, lines ) =
            String.foldl step ( state, [] ) chunk
    in
    ( Editor next, List.reverse lines )
