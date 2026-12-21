port module Main exposing (main)

import Browser
import Guide exposing (Effect(..), Model, Msg(..), Phase(..), Stage(..))
import Html exposing (Html, aside, b, button, code, dd, details, div, dl, dt, form, h2, input, label, option, p, pre, section, select, small, span, summary, text, textarea)
import Html.Attributes exposing (attribute, checked, class, disabled, for, hidden, id, maxlength, property, selected, spellcheck, type_, value)
import Html.Events exposing (on, onCheck, onClick, onInput, onSubmit)
import Json.Decode as D
import Json.Encode as E
import LineEditor
import Protocol exposing (Info, Request, Settings)


port execute : Request -> Cmd msg


port reply : (D.Value -> msg) -> Sub msg


port copyExample : () -> Cmd msg


port copied : (Bool -> msg) -> Sub msg


transition : Msg -> Model -> ( Model, Cmd Msg )
transition msg model =
    let
        ( updated, effect ) =
            Guide.update msg model
    in
    case effect of
        None ->
            ( updated, Cmd.none )

        Call request ->
            ( updated, execute request )

        CopyShell ->
            ( updated, copyExample () )


main : Program () Model Msg
main =
    Browser.element
        { init = \_ -> transition (Configure Guide.init.settings) Guide.init
        , view = view
        , update = transition
        , subscriptions = \_ -> Sub.batch [ reply Receive, copied Copied ]
        }


system : Int -> String
system os =
    case os of
        1 ->
            "macOS"

        2 ->
            "Windows"

        _ ->
            "Linux"


choose : String -> String -> Int -> (Int -> Settings) -> Html Msg
choose key caption os change =
    label []
        [ text caption
        , select [ id key, onInput (String.toInt >> Maybe.withDefault os >> change >> Configure) ]
            (List.map (\i -> option [ value (String.fromInt i), selected (os == i) ] [ text (system i) ]) [ 0, 1, 2 ])
        ]


heading : String -> Html Msg
heading caption =
    b [ class "label" ] [ text caption ]


controls : Settings -> Stage -> Bool -> Html Msg
controls settings stage blocked =
    let
        step : Html Msg
        step =
            case Guide.next stage of
                Just ( name, _ ) ->
                    button [ id "next", disabled blocked, onClick (Submit name) ]
                        [ text (String.fromInt (Guide.number stage + 1) ++ ". " ++ name ++ " →") ]

                Nothing ->
                    button [ id "next", disabled True ] [ text "Complete ✓" ]
    in
    section [ class "controls", attribute "aria-label" "Transfer controls" ]
        [ div [ class "row" ] [ heading "01 / Sample tree", button [ id "reset", onClick (Submit "reset") ] [ text "↺ Reset" ] ]
        , div [ class "route" ]
            [ choose "from" "From" settings.from (\os -> { settings | from = os })
            , span [ attribute "aria-hidden" "true" ] [ text "→" ]
            , choose "to" "To" settings.to (\os -> { settings | to = os })
            ]
        , label [ for "bytes" ] [ text "photo.jpg · sample attribute in hex" ]
        , input [ id "bytes", value settings.bytes, maxlength 95, spellcheck False, attribute "autocomplete" "off", attribute "aria-describedby" "hint", onInput (\s -> Configure { settings | bytes = s }) ] []
        , small [ id "hint" ] [ text "1–32 byte pairs. Changing any setting resets both workspaces." ]
        , label [ class "check" ]
            [ input [ type_ "checkbox", id "keep", checked settings.preserve, onCheck (\keep -> Configure { settings | preserve = keep }) ] []
            , text "Preserve com.apple.quarantine"
            ]
        , div [ class "actions" ]
            [ step, button [ id "run", disabled (blocked || stage == Inspected), onClick (Submit "run") ] [ text "Run all" ] ]
        , p [ class "recipe" ] [ text "Transfer commands", code [] [ text ("xattr-stream dump --json -r ." ++ flag settings ++ " > attrs.jsonl\nxattr-stream load" ++ flag settings ++ " < attrs.jsonl") ] ]
        ]


flag : Settings -> String
flag settings =
    if settings.preserve then
        " --preserve-quarantine"

    else
        ""


terminal : Model -> Html Msg
terminal model =
    case model.terminalError of
        Just message ->
            p [ attribute "role" "alert" ] [ text message ]

        Nothing ->
            let
                line : { text : String, cursor : Int }
                line =
                    LineEditor.snapshot model.editor

                frame : E.Value
                frame =
                    E.object
                        [ ( "prefix", E.string "demo> " )
                        , ( "text", E.string line.text )
                        , ( "cursor", E.int line.cursor )
                        , ( "output", E.list E.string model.output )
                        ]

                event : String -> (String -> Msg) -> Html.Attribute Msg
                event name msg =
                    on name (D.map msg (D.field "detail" D.string))
            in
            div [ id "terminal", class "terminal" ]
                [ heading "Ghostty / command prompt"
                , Html.node "xs-prompt" [ property "frame" frame, event "keys" Keys, event "insert" Paste, event "unavailable" TerminalFailed ] []
                , small [] [ text "Type help for tour commands or xattr-stream --help for the CLI. Use ↑ to recall a command." ]
                ]


cli : Model -> Bool -> Html Msg
cli model blocked =
    section [ class "cli", attribute "aria-label" "Command workspace" ]
        [ heading "03 / Try the CLI"
        , p [] [ text ("Edit a separate " ++ system model.settings.from ++ " copy of photo.jpg and album/notes.txt. Use spaces between arguments. No shell expansion or quoting.") ]
        , form [ onSubmit (Submit ("xattr-stream " ++ model.invocation)) ]
            [ label [ for "command" ] [ code [] [ text "xattr-stream" ], text " arguments" ]
            , input [ id "command", value model.invocation, maxlength 243, spellcheck False, onInput Invoke ] []
            , label [ for "stdin" ] [ text "Standard input for put or load" ]
            , textarea [ id "stdin", value model.stdin, maxlength 8192, spellcheck False, onInput Stdin ] []
            , div [ class "actions" ]
                [ button [ type_ "submit", id "execute", disabled blocked ] [ text "Run command" ]
                , button [ type_ "button", disabled blocked, onClick (Submit "--help") ] [ text "CLI help" ]
                ]
            ]
        , terminal model
        , case model.result of
            Just result ->
                div [ id "result", attribute "role" "status" ]
                    [ b [] [ text ("Exit " ++ String.fromInt result.status) ]
                    , pre [ id "stdout" ] [ text result.stdout ]
                    , pre [ id "stderr" ] [ text result.stderr ]
                    ]

            Nothing ->
                div [] []
        ]


inspector : Settings -> Stage -> Info -> Html Msg
inspector settings stage info =
    let
        side : Int -> String -> Html Msg
        side os key =
            span [ id key, class "file" ] [ text (system os) ]

        restored : Bool
        restored =
            Guide.number stage >= 3
    in
    div [ id "data" ]
        [ div [ class ("diagram step" ++ String.fromInt (Guide.number stage)) ]
            [ side settings.from "origin", span [ id "packet" ] [ text "attrs.jsonl" ], side settings.to "dest" ]
        , dl []
            [ dt [] [ text "photo.jpg · source key" ]
            , dd [] [ text info.source ]
            , dt []
                [ text
                    (if restored then
                        "Destination key"

                     else
                        "Destination key (preview)"
                    )
                ]
            , dd [] [ text info.destination ]
            , dt [] [ text "Quarantine" ]
            , dd []
                [ text
                    (if settings.preserve then
                        "Preserved on dump and restore"

                     else
                        "Omitted from dump"
                    )
                ]
            , dt [] [ text "sample · input → printable-binary → output" ]
            , dd []
                [ text
                    (info.original
                        ++ " → "
                        ++ info.encoded
                        ++ " → "
                        ++ (if restored then
                                info.restored

                            else
                                "…"
                           )
                    )
                ]
            ]
        , pre [] [ text (String.join "\n" (List.map (\row -> row.path ++ " / " ++ row.key ++ "\n" ++ row.value) info.inspection)) ]
        ]


status : Phase -> Html Msg
status phase =
    p [ id "message", attribute "role" "status" ]
        (case phase of
            Loading ->
                [ text "Loading WebAssembly…" ]

            Running _ _ ->
                [ text "Running… ", button [ onClick Cancel ] [ text "Cancel" ] ]

            Canceled ->
                [ text "Canceled. Reset to start again." ]

            Success message ->
                [ text message ]

            Failure error ->
                [ span [ class "error" ] [ text error ] ]
        )


plot : Model -> Html Msg
plot model =
    let
        stage : Int
        stage =
            Guide.number model.stage

        record : String
        record =
            case model.info of
                Just info ->
                    info.archive

                Nothing ->
                    ""
    in
    section [ class "plot", attribute "aria-label" "Transfer results" ]
        [ div [ class "row" ] [ heading "02 / File inspector", span [ id "step" ] [ text (String.fromInt stage ++ " / 4") ] ]
        , div [ class "track" ]
            (List.indexedMap
                (\i name ->
                    span
                        [ class
                            (if i < stage then
                                "done"

                             else
                                ""
                            )
                        ]
                        [ text name ]
                )
                [ "Dump", "Move", "Restore", "Inspect" ]
            )
        , status model.phase
        , case model.info of
            Just info ->
                inspector model.settings model.stage info

            Nothing ->
                div [] []
        , details [ id "archive", property "open" (E.bool model.archiveOpen), on "toggle" (D.map Archive (D.at [ "target", "open" ] D.bool)) ]
            [ summary [] [ text "View dump" ]
            , pre [ id "json" ]
                [ text
                    (if String.isEmpty record then
                        "Run Dump to see the JSON Lines records."

                     else
                        record
                    )
                ]
            ]
        ]


view : Model -> Html Msg
view model =
    let
        blocked : Bool
        blocked =
            case model.phase of
                Running _ _ ->
                    True

                _ ->
                    model.info == Nothing
    in
    div []
        [ div [ class "row bar" ]
            [ h2 [] [ text "Metadata round trip" ]
            , button [ id "copy", onClick Copy, disabled (model.copyLabel == "Copying…") ] [ text model.copyLabel ]
            , span [ id "state" ]
                [ text
                    (if model.info == Nothing then
                        "Local workspace"

                     else
                        "● Local WASM"
                    )
                ]
            ]
        , div [ id "fallback", hidden (model.info /= Nothing) ] [ text "The shell example and reference also work without WebAssembly." ]
        , div [ id "live", class "split" ] [ controls model.settings model.stage blocked, plot model, cli model blocked ]
        , aside [] [ text "The C CLI and Zig library run locally in WebAssembly. Move copies two synthetic files without attributes. No host files, uploads, storage, OS permissions or filesystem limit checks. Use stdin for load. Each path holds up to 32 attributes. Input is limited to 8 KiB. On real files, pass --preserve-quarantine on both dump and load to keep quarantine." ]
        ]
