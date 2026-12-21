{ pkgs, src, zig, zigEnv }:
let
  elm = pkgs.elmPackages.elm;
  deps = (builtins.fromJSON (builtins.readFile ./elm.json)).dependencies;
  licenses = pkgs.lib.concatStringsSep "\n" (pkgs.lib.mapAttrsToList (name: version: ''
    printf '\n%s\n' ${pkgs.lib.escapeShellArg name} >> elm-licenses
    cat "$ELM_HOME/${elm.version}/packages/${name}/${version}/LICENSE" >> elm-licenses
  '') (deps.direct // deps.indirect));
  ghostty = pkgs.fetchurl {
    url = "https://registry.npmjs.org/ghostty-web/-/ghostty-web-0.4.0.tgz";
    hash = "sha256-kL9HO2x/Q6teUu6Y2CleBPscawe5KOl5VInfHoy4gC4=";
  };
in
pkgs.stdenvNoCC.mkDerivation {
  name = "xattr-stream-pages";
  inherit src;
  nativeBuildInputs = [ elm zig pkgs.nodejs pkgs.pandoc pkgs.librsvg ];
  FONTCONFIG_FILE = pkgs.makeFontsConf { fontDirectories = [ pkgs.dejavu_fonts ]; };
  dontConfigure = true;
  dontFixup = true;
  buildPhase = import ./nix/elm-home.nix {
    inherit pkgs elm;
    projects = [ { elmJson = ./elm.json; sources = import ./elm-srcs.nix; } ];
  } + ''
    export HOME="$TMPDIR" GHCRTS="-N2"
    (
      cd web
      elm make src/Main.elm --optimize --output=elm.js
      ${licenses}
    )
    ${zigEnv}
    zig build pages-wasm
    tar -xzf ${ghostty} package/dist/ghostty-web.umd.cjs package/LICENSE
    pb=$(sed -n 's/.*\.hash = "\(printable_binary-[^"]*\)".*/\1/p' build.zig.zon)
    cp "zig-pkg/$pb/LICENSE" printable-binary-LICENSE
    bash web/build-cli "zig-pkg/$pb"
    node web/test.mjs
  '';
  installPhase = ''
    mkdir -p "$out"
    node web/generate.mjs "$out"
    rsvg-convert -w 1200 -h 630 web/preview.svg > "$out/preview.png"
    rsvg-convert -w 180 -h 180 web/icon.svg > "$out/icon.png"
    cp web/icon.svg "$out"
    cp "$out/README.html" "$out/index.html"
  '';
}
