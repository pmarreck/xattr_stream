module Guide exposing (Effect(..), Model, Msg(..), Phase(..), Stage(..), init, next, number, update)

import Json.Decode as D
import LineEditor exposing (Editor)
import Protocol exposing (Info, Reply, Request, Settings)


type Stage
    = Sample
    | Dumped
    | Moved
    | Restored
    | Inspected


number : Stage -> Int
number stage =
    case stage of
        Sample ->
            0

        Dumped ->
            1

        Moved ->
            2

        Restored ->
            3

        Inspected ->
            4


next : Stage -> Maybe ( String, Stage )
next stage =
    case stage of
        Sample ->
            Just ( "Dump", Dumped )

        Dumped ->
            Just ( "Move", Moved )

        Moved ->
            Just ( "Restore", Restored )

        Restored ->
            Just ( "Inspect", Inspected )

        Inspected ->
            Nothing


type Phase
    = Loading
    | Running Stage String
    | Success String
    | Failure String
    | Canceled


type alias Model =
    { phase : Phase
    , serial : Int
    , settings : Settings
    , stage : Stage
    , editor : Editor
    , info : Maybe Info
    , output : List String
    , invocation : String
    , stdin : String
    , result : Maybe Reply
    , terminalError : Maybe String
    , copyLabel : String
    , archiveOpen : Bool
    }


type Msg
    = Receive D.Value
    | Configure Settings
    | Keys String
    | Paste String
    | TerminalFailed String
    | Invoke String
    | Stdin String
    | Submit String
    | Cancel
    | Copy
    | Copied Bool
    | Archive Bool


type Effect
    = None
    | Call Request
    | CopyShell


init : Model
init =
    { phase = Loading
    , serial = 0
    , settings = { from = 1, to = 0, bytes = "00 ff 41", preserve = False }
    , stage = Sample
    , editor = LineEditor.init { limit = 256, historyLimit = 32 }
    , info = Nothing
    , output = [ "Type help or run." ]
    , invocation = "dump --json photo.jpg"
    , stdin = ""
    , result = Nothing
    , terminalError = Nothing
    , copyLabel = "Copy shell example"
    , archiveOpen = False
    }


fail : String -> Model -> ( Model, Effect )
fail message model =
    ( { model | phase = Failure message, output = [ String.left 120 message ], result = Nothing }, None )


request : Bool -> Stage -> String -> List String -> Model -> ( Model, Effect )
request reset stage command args model =
    let
        serial : Int
        serial =
            model.serial + 1
    in
    ( { model | serial = serial, phase = Running stage command, result = Nothing }
    , Call { id = serial, settings = model.settings, stage = number stage, args = args, stdin = model.stdin, reset = reset }
    )


configure : Settings -> Model -> ( Model, Effect )
configure settings model =
    let
        digits : String
        digits =
            String.replace " " "" settings.bytes

        fresh : Model
        fresh =
            { model | settings = settings, info = Nothing, stage = Sample, archiveOpen = False, output = init.output }
    in
    if String.isEmpty digits || String.length digits > 64 || modBy 2 (String.length digits) /= 0 || not (String.all Char.isHexDigit digits) then
        fail "Enter 1–32 hex byte pairs, like 00 ff 41." fresh

    else
        request True Sample "" [] fresh


submit : String -> Model -> ( Model, Effect )
submit input model =
    let
        line : String
        line =
            String.trim input

        word : String
        word =
            String.toLower line
    in
    if word == "reset" then
        configure init.settings { init | serial = model.serial, terminalError = model.terminalError }

    else if word == "help" then
        ( { model | output = [ "dump > move > restore > inspect", "run = all steps | reset = start over", "Try: xattr-stream --help" ] }, None )

    else if model.info == Nothing then
        ( model, None )

    else if word == "run" then
        request False Inspected "run" [] model

    else if List.member word [ "dump", "move", "restore", "inspect" ] then
        case next model.stage of
            Just ( name, stage ) ->
                if String.toLower name == word then
                    request False stage word [] model

                else
                    fail ("Next step is " ++ name ++ ".") model

            Nothing ->
                fail "Type reset to start over." model

    else
        let
            args : List String
            args =
                case String.words line of
                    "xattr-stream" :: rest ->
                        rest

                    words ->
                        words
        in
        if String.isEmpty line || List.isEmpty args || String.length line > 256 || List.length args > 64 || String.contains "\u{0000}" line then
            fail "Enter 1–64 arguments within 256 characters." model

        else
            request False model.stage ("xattr-stream " ++ String.join " " args) args { model | invocation = String.join " " args }


complete : Stage -> String -> Reply -> Model -> ( Model, Effect )
complete stage command reply model =
    if List.length reply.info.messages /= number stage || reply.status < 0 || reply.status > 255 then
        fail "Unexpected engine result. Reset to try again." model

    else
        let
            custom : Bool
            custom =
                String.startsWith "xattr-stream " command

            message : String
            message =
                if custom then
                    command ++ " · exit " ++ String.fromInt reply.status

                else
                    List.reverse reply.info.messages |> List.head |> Maybe.withDefault "Two sample files. Start with Dump."

            output : List String
            output =
                if custom then
                    [ message, String.left 160 (String.trim (reply.stdout ++ reply.stderr)) ]

                else if stage == Sample then
                    init.output

                else
                    reply.info.messages
        in
        ( { model
            | stage = stage
            , info = Just reply.info
            , phase =
                if reply.status == 0 then
                    Success message

                else
                    Failure message
            , output = output
            , result =
                if custom then
                    Just reply

                else
                    Nothing
            , archiveOpen =
                if custom then
                    model.archiveOpen

                else
                    stage == Dumped
          }
        , None
        )


update : Msg -> Model -> ( Model, Effect )
update msg model =
    case msg of
        Receive value ->
            case model.phase of
                Running stage command ->
                    case Protocol.decode value of
                        Ok ( serial, result ) ->
                            if serial /= model.serial then
                                ( model, None )

                            else
                                case result of
                                    Err error ->
                                        fail error model

                                    Ok reply ->
                                        complete stage command reply model

                        Err _ ->
                            fail "Malformed engine reply." model

                _ ->
                    ( model, None )

        Configure settings ->
            configure settings model

        Cancel ->
            ( { model | phase = Canceled, serial = model.serial + 1, result = Nothing }, None )

        Keys data ->
            let
                ( editor, lines ) =
                    LineEditor.feed data model.editor

                edited : Model
                edited =
                    { model | editor = editor }
            in
            case lines of
                [] ->
                    ( edited, None )

                [ line ] ->
                    submit line edited

                _ ->
                    fail "Enter one command at a time." edited

        Paste text ->
            ( { model | editor = LineEditor.paste text model.editor }, None )

        TerminalFailed message ->
            ( { model | terminalError = Just message }, None )

        Submit line ->
            submit line model

        Invoke line ->
            ( { model | invocation = line }, None )

        Stdin text ->
            ( { model | stdin = text }, None )

        Copy ->
            ( { model | copyLabel = "Copying…" }, CopyShell )

        Copied ok ->
            ( { model
                | copyLabel =
                    if ok then
                        "Copied"

                    else
                        "Select the example to copy"
              }
            , None
            )

        Archive open ->
            ( { model | archiveOpen = open }, None )
