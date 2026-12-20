# elm-test-rs builds its test runner from this Elm package, which elm.json
# does not list, so elm2nix cannot pin it. elm-test-rs 3.0.1 requires 6.0.0;
# its other dependencies are already in elm-srcs.nix. When nixpkgs updates
# elm-test-rs and it reports "there is no version of
# mpizenberg/elm-test-runner in X", pin version X here with the sha256 from
# `nix-prefetch-url https://github.com/mpizenberg/elm-test-runner/archive/X.tar.gz`.
{
  "mpizenberg/elm-test-runner" = {
    sha256 = "sha256-l6fPPqGysydG8lhcY/U8sRO8CWisF3cm1Qpj8egtWF0=";
    version = "6.0.0";
  };
}
