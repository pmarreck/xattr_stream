module GuideTest exposing (suite)

import Expect
import Guide exposing (Effect(..), Model, Msg(..), Phase(..), Stage(..))
import Json.Encode as E
import Protocol
import Test exposing (Test, describe, test)


advance : Msg -> Model -> Model
advance message model =
    Guide.update message model |> Tuple.first


response : Int -> Int -> E.Value
response serial status =
    E.object
        [ ( "id", E.int serial )
        , ( "status", E.int status )
        , ( "info"
          , E.object
                [ ( "source", E.string "title" )
                , ( "destination", E.string "user.title" )
                , ( "original", E.string "41" )
                , ( "encoded", E.string "A" )
                , ( "restored", E.string "" )
                , ( "archive", E.string "" )
                , ( "messages", E.list E.string [] )
                , ( "inspection", E.list E.string [] )
                ]
          )
        , ( "stdout", E.string "" )
        , ( "stderr", E.string "" )
        ]


loading : Model
loading =
    advance (Configure Guide.init.settings) Guide.init


ready : Model
ready =
    advance (Receive (response 1 0)) loading


suite : Test
suite =
    describe "Interactive README"
        [ test "stale completion cannot replace the new workspace" <|
            \_ ->
                advance (Receive (response 0 0)) loading |> Expect.equal loading
        , test "malformed stale payloads cannot fail the current request" <|
            \_ ->
                advance (Receive (E.object [ ( "id", E.int 0 ) ])) loading |> Expect.equal loading
        , test "reset invalidates requests and clears history" <|
            \_ ->
                ready
                    |> advance (Keys "run\u{000D}")
                    |> advance (Submit "reset")
                    |> advance (Receive (response 2 0))
                    |> .phase
                    |> Expect.equal (Running Sample "")
        , test "canceled work cannot succeed" <|
            \_ ->
                loading |> advance Cancel |> advance (Receive (response 1 0)) |> .phase |> Expect.equal Canceled
        , test "reject a malformed response" <|
            \_ ->
                advance (Receive E.null) loading |> .phase |> Expect.equal (Failure "Malformed engine reply.")
        , test "reject invalid hex before sending" <|
            \_ ->
                let
                    setup : Protocol.Settings
                    setup =
                        ready.settings
                in
                Guide.update (Configure { setup | bytes = "ffa" }) ready |> Tuple.second |> Expect.equal None
        , test "middle insertion executes the same transfer as direct entry" <|
            \_ ->
                Guide.update (Keys "rn\u{001B}[Du\u{000D}") ready
                    |> Tuple.second
                    |> Expect.equal (Tuple.second (Guide.update (Submit "run") ready))
        , test "commands carry structured argv and stdin" <|
            \_ ->
                case Guide.update (Submit "xattr-stream put photo.jpg title") (advance (Stdin "winter sky") ready) of
                    ( _, Call request ) ->
                        Expect.equal ( [ "put", "photo.jpg", "title" ], "winter sky" ) ( request.args, request.stdin )

                    _ ->
                        Expect.fail "Missing CLI effect"
        , test "nonzero status records failure and recovery clears it" <|
            \_ ->
                let
                    failed : Model
                    failed =
                        ready |> advance (Submit "--badflag") |> advance (Receive (response 2 2))

                    recovered : Model
                    recovered =
                        failed |> advance (Submit "--help") |> advance (Receive (response 3 0))
                in
                Expect.equal ( Failure "xattr-stream --badflag · exit 2", Success "xattr-stream --help · exit 0" ) ( failed.phase, recovered.phase )
        ]
