{ pkgs, src, zig, zigEnv }:
let
  ghostty = pkgs.fetchurl {
    url = "https://registry.npmjs.org/ghostty-web/-/ghostty-web-0.4.0.tgz";
    hash = "sha256-kL9HO2x/Q6teUu6Y2CleBPscawe5KOl5VInfHoy4gC4=";
  };
in
pkgs.stdenvNoCC.mkDerivation {
  name = "xattr-stream-pages";
  inherit src;
  nativeBuildInputs = [ zig pkgs.nodejs pkgs.pandoc pkgs.librsvg ];
  FONTCONFIG_FILE = pkgs.makeFontsConf { fontDirectories = [ pkgs.dejavu_fonts ]; };
  dontConfigure = true;
  dontFixup = true;
  buildPhase = ''
    ${zigEnv}
    zig build pages-wasm
    tar -xzf ${ghostty} package/dist/ghostty-web.umd.cjs package/LICENSE
    pb=$(sed -n 's/.*\.hash = "\(printable_binary-[^"]*\)".*/\1/p' build.zig.zon)
    cp "zig-pkg/$pb/LICENSE" printable-binary-LICENSE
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
