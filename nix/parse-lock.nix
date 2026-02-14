# parse-lock.nix
#    :: { runCommand, yq-go }
#    -> { lockFile :: Path }
#    -> { snapshot :: { url :: String, sha256 :: String, size :: Int }
#       , packages :: [ { name :: String
#                       , version :: String
#                       , cabalSha256 :: String
#                       , cabalSize :: Int
#                       , treeSha256 :: String
#                       , treeSize :: Int
#                       } ]
#       }
#
# Parse a stack.yaml.lock file (YAML) and extract structured data.
#
# IFD USAGE (to be eliminated with RFC 92):
# - Runs yq to convert YAML to JSON
# - Reads the resulting JSON at eval time
#
{ runCommand, yq-go }:

{ lockFile }:

let
  # Convert YAML to JSON using yq (IFD)
  lockJson =
    runCommand "stack-lock.json"
      {
        nativeBuildInputs = [ yq-go ];
      }
      ''
        yq -o=json < ${lockFile} > $out
      '';

  lock = builtins.fromJSON (builtins.readFile lockJson);

  # ---------------------------------------------------------------
  # String utilities for parsing hackage strings
  # ---------------------------------------------------------------

  # Split a string by a delimiter (single character)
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

  # Check if a character is a digit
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

  # Split "name-version" where version starts with a digit
  # e.g., "configurator-pg-0.2.11" -> { name = "configurator-pg"; version = "0.2.11"; }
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

  # Parse a hackage string like "configurator-pg-0.2.11@sha256:abc123,2850"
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

  # ---------------------------------------------------------------
  # Parse snapshot
  # ---------------------------------------------------------------

  snapshotCompleted = (builtins.elemAt lock.snapshots 0).completed;

  snapshot = {
    url = snapshotCompleted.url;
    sha256 = snapshotCompleted.sha256;
    size = snapshotCompleted.size;
  };

  # ---------------------------------------------------------------
  # Parse packages (extra-deps)
  # ---------------------------------------------------------------

  parsePackage =
    pkg:
    let
      hackage = parseHackage pkg.completed.hackage;
      pantryTree = pkg.completed.pantry-tree;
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

  packages = map parsePackage (lock.packages or [ ]);

in
{
  inherit snapshot packages;
}
