module Protocol exposing (Attribute, Info, Reply, Request, Settings, decode)

import Json.Decode as D exposing (Decoder)


type alias Settings =
    { from : Int, to : Int, preserve : Bool, bytes : String }


type alias Request =
    { id : Int, settings : Settings, stage : Int, args : List String, stdin : String, reset : Bool }


type alias Attribute =
    { path : String, key : String, value : String }


type alias Info =
    { source : String
    , destination : String
    , original : String
    , encoded : String
    , restored : String
    , archive : String
    , messages : List String
    , inspection : List Attribute
    }


type alias Reply =
    { info : Info, status : Int, stderr : String, stdout : String }


string : String -> Decoder String
string key =
    D.field key D.string


info : Decoder Info
info =
    D.map8 Info
        (string "source")
        (string "destination")
        (string "original")
        (string "encoded")
        (string "restored")
        (string "archive")
        (D.field "messages" (D.list D.string))
        (D.field "inspection" (D.list (D.map3 Attribute (string "path") (string "key") (string "value"))))


decode : D.Value -> Result D.Error ( Int, Result String Reply )
decode =
    D.decodeValue
        (D.map2 Tuple.pair
            (D.field "id" D.int)
            (D.oneOf
                [ D.map Err (string "error")
                , D.map Ok (D.map4 Reply (D.field "info" info) (D.field "status" D.int) (string "stderr") (string "stdout"))
                , D.succeed (Err "Malformed engine reply.")
                ]
            )
        )
