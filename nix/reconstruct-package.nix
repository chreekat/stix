# reconstruct-package.nix
#    :: { pkgs :: Nixpkgs }
#    -> { treeSha256 :: String, name :: String? }
#    -> Derivation
#
# Reconstruct a Hackage package source directory from Casa blobs.
#
# Given a pantry tree SHA256, this:
# 1. Fetches the tree blob from Casa (FOD)
# 2. Parses it using parse-pantry-tree to get the file manifest
# 3. Uses IFD to read the manifest into Nix
# 4. Fetches each file blob from Casa (FOD per file)
# 5. Assembles everything into a source directory
#
# IFD USAGE (to be eliminated in Milestone 6 with RFC 92):
# - callCabal2nix: parses .cabal file at eval time
# - builtins.readFile treeJson: reads parsed manifest at eval time
#
# Usage:
#   reconstructPackage {
#     treeSha256 = "7b4daa...";
#     name = "configurator-pg-0.2.11";
#   }
#
{ pkgs }:

{
  treeSha256,
  name ? "casa-package-${builtins.substring 0 12 treeSha256}",
}:

let
  fetchCasaBlob = import ./fetch-casa-blob.nix { inherit (pkgs) fetchurl; };

  # Step 1: Fetch the tree blob
  treeBlob = fetchCasaBlob { sha256 = treeSha256; };

  # Step 2: Parse the tree blob to JSON
  # NOTE: callCabal2nix uses IFD (reads .cabal at eval time)
  parsePantryTree = pkgs.haskellPackages.callCabal2nix "stack-lock" ./.. { };

  treeJson = pkgs.runCommand "tree-manifest-${builtins.substring 0 12 treeSha256}.json" { } ''
    ${parsePantryTree}/bin/parse-pantry-tree < ${treeBlob} > $out
  '';

  # Step 3: IFD - read the JSON manifest into Nix
  manifest = builtins.fromJSON (builtins.readFile treeJson);

  # Step 4: Fetch each file blob
  fetchedFiles = map (entry: {
    inherit (entry) path size;
    executable = entry.type == "executable";
    blob = fetchCasaBlob { sha256 = entry.sha256; };
  }) manifest;

  # Step 5: Assemble into a directory
  assembleScript =
    let
      copyCommands = builtins.concatStringsSep "\n" (
        map (
          file:
          let
            dir = builtins.dirOf file.path;
            mkdirCmd = if dir == "." then "" else ''mkdir -p "$out/${dir}"'';
            chmodCmd = if file.executable then ''chmod +x "$out/${file.path}"'' else "";
          in
          ''
            ${mkdirCmd}
            cp ${file.blob} "$out/${file.path}"
            ${chmodCmd}
          ''
        ) fetchedFiles
      );
    in
    copyCommands;

in
pkgs.runCommand name { } ''
  mkdir -p $out
  ${assembleScript}
''
