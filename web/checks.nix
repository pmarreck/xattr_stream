{ pkgs }:
let
  inherit (pkgs) elmPackages;
  inherit (elmPackages) elm;
in
pkgs.stdenvNoCC.mkDerivation {
  name = "xattr-stream-elm-checks";
  src = pkgs.lib.fileset.toSource {
    root = ./.;
    fileset = pkgs.lib.fileset.unions [
      ./elm.json ./shared/ghostty/v1/LineEditor.elm ./tests ./review/elm.json ./review/src
    ];
  };
  nativeBuildInputs = [ elm elmPackages.elm-format elmPackages.elm-test-rs elmPackages.elm-review pkgs.nodejs ];
  buildPhase = import ./nix/elm-home.nix {
    inherit pkgs elm;
    projects = [
      { elmJson = ./elm.json; sources = import ./elm-srcs.nix; }
      { elmJson = ./review/elm.json; sources = import ./review/elm-srcs.nix; }
    ];
    extraSources = [ (import ./nix/test-runner-srcs.nix) ];
  } + ''
    export HOME="$TMPDIR" GHCRTS="-N2" ELM_TEST_PROCESSES=1
    elm-format --validate shared tests review/src
    elm make shared/ghostty/v1/LineEditor.elm --optimize --output=/dev/null
    elm-test-rs --offline --compiler "$(command -v elm)" --workers 1
    elm-review --offline --compiler "$(command -v elm)"
  '';
  installPhase = "touch $out";
}
