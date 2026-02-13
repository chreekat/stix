# parse-snapshot.nix
#    :: { runCommand, yq-go }
#    -> { snapshotYaml :: Path }
#    -> { compiler :: String
#       , ghcVersion :: String
#       , packages :: [ { name :: String
#                       , version :: String
#                       , cabalSha256 :: String
#                       , cabalSize :: Int
#                       , treeSha256 :: String
#                       , treeSize :: Int
#                       } ]
#       , flags :: AttrSet
#       , hidden :: AttrSet
#       }
#
# Parse a Stackage snapshot YAML file and extract package information.
#
# IFD USAGE (to be eliminated with RFC 92):
# - Runs yq to convert YAML to JSON
# - Reads the resulting JSON at eval time
#
{ runCommand, yq-go }:

{ snapshotYaml }:

let
  # Convert YAML to JSON using yq (IFD)
  snapshotJson =
    runCommand "snapshot.json"
      {
        nativeBuildInputs = [ yq-go ];
      }
      ''
        yq -o=json < ${snapshotYaml} > $out
      '';

  # Read and parse the JSON (IFD)
  snapshot = builtins.fromJSON (builtins.readFile snapshotJson);

  # Helper: check if a character is a digit
  isDigit =
    c:
    builtins.elem c [
      "0"
      "1"
      "2"
      "3"
      "4"
      "5"
      "6"
      "7"
      "8"
      "9"
    ];

  # Helper: split string by delimiter
  split =
    delim: str:
    let
      len = builtins.stringLength str;
      go =
        pos: acc: curr:
        if pos >= len then
          acc ++ [ curr ]
        else
          let
            c = builtins.substring pos 1 str;
          in
          if c == delim then go (pos + 1) (acc ++ [ curr ]) "" else go (pos + 1) acc (curr + c);
    in
    go 0 [ ] "";

  # Helper: split "name-version" where version starts with a digit
  splitNameVersion =
    str:
    let
      parts = split "-" str;
      len = builtins.length parts;
      findVersionStart =
        idx:
        if idx >= len then
          len
        else
          let
            part = builtins.elemAt parts idx;
          in
          if builtins.stringLength part > 0 && isDigit (builtins.substring 0 1 part) then
            idx
          else
            findVersionStart (idx + 1);
      versionStartIdx = findVersionStart 0;
      nameParts = builtins.genList (i: builtins.elemAt parts i) versionStartIdx;
      versionParts = builtins.genList (i: builtins.elemAt parts (versionStartIdx + i)) (
        len - versionStartIdx
      );
    in
    {
      name = builtins.concatStringsSep "-" nameParts;
      version = builtins.concatStringsSep "-" versionParts;
    };

  # Parse a hackage string: "name-version@sha256:hash,size"
  parseHackage =
    hackageStr:
    let
      atParts = split "@" hackageStr;
      nameVersionStr = builtins.elemAt atParts 0;
      hashSizeStr = builtins.elemAt atParts 1;
      nv = splitNameVersion nameVersionStr;
      afterSha256 = builtins.elemAt (split ":" hashSizeStr) 1;
      hashSizeParts = split "," afterSha256;
      cabalSha256 = builtins.elemAt hashSizeParts 0;
      cabalSize = builtins.fromJSON (builtins.elemAt hashSizeParts 1);
    in
    {
      inherit (nv) name version;
      inherit cabalSha256 cabalSize;
    };

  # Parse a single package entry
  parsePackage =
    pkg:
    let
      hackage = parseHackage pkg.hackage;
      pantryTree = pkg.pantry-tree;
    in
    {
      inherit (hackage)
        name
        version
        cabalSha256
        cabalSize
        ;
      treeSha256 = pantryTree.sha256;
      treeSize = pantryTree.size;
    };

  # Parse GHC version from compiler string (e.g., "ghc-9.6.6" -> "9.6.6")
  parseGhcVersion =
    compilerStr:
    let
      parts = split "-" compilerStr;
    in
    if builtins.length parts >= 2 then builtins.elemAt parts 1 else compilerStr;

  # The resolver field contains { compiler = "ghc-X.Y.Z"; }
  resolverData = snapshot.resolver or { };
  compilerStr = resolverData.compiler or snapshot.compiler or "ghc-unknown";

in
{
  compiler = compilerStr;
  ghcVersion = parseGhcVersion compilerStr;
  packages = map parsePackage snapshot.packages;
  flags = snapshot.flags or { };
  hidden = snapshot.hidden or { };
}
