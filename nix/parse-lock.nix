# parse-lock.nix
#    :: { lockFile :: Path }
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
# Parse a stack.yaml.lock JSON file and extract structured data.

{ lockFile }:

let
  lock = builtins.fromJSON (builtins.readFile lockFile);

  # ---------------------------------------------------------------
  # String utilities (Nix has limited string manipulation)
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

  # Split "name-version" where version starts with a digit after the last applicable hyphen.
  # e.g., "configurator-pg-0.2.11" -> { name = "configurator-pg"; version = "0.2.11"; }
  # e.g., "fuzzyset-0.2.4" -> { name = "fuzzyset"; version = "0.2.4"; }
  splitNameVersion =
    str:
    let
      parts = split "-" str;
      len = builtins.length parts;

      # Find the index where version starts (first part that begins with a digit)
      findVersionStart =
        idx:
        if idx >= len then
          len # No version found, shouldn't happen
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
  # Returns { name, version, cabalSha256, cabalSize }
  parseHackage =
    hackageStr:
    let
      # Split on "@"
      atParts = split "@" hackageStr;
      nameVersionStr = builtins.elemAt atParts 0;
      hashSizeStr = builtins.elemAt atParts 1; # "sha256:abc123,2850"

      # Parse name and version
      nv = splitNameVersion nameVersionStr;

      # Parse "sha256:abc123,2850"
      afterSha256 = builtins.elemAt (split ":" hashSizeStr) 1; # "abc123,2850"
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
  # Parse packages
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

  packages = map parsePackage lock.packages;

in
{
  inherit snapshot packages;
}
