# build-stack-project.nix (RFC 92 version)
#
# Build a Haskell stack project from its lock file using RFC 92 dynamic derivations.
# This eliminates IFD (Import From Derivation) making it compatible with Hydra and pure eval.
#
# Strategy:
# - At eval time: parse lock file (local), fetch snapshot YAML and tree blobs (FODs)
# - Planner (build time): parse snapshot, parse tree blobs, run cabal2nix, generate build .drv
# - Dynamic derivation: fetch file blobs from Casa, assemble sources, build with GHC
#
# Requires these experimental features in your NixOS config:
#   nix.settings.experimental-features = [
#     "nix-command" "flakes" "ca-derivations" "dynamic-derivations" "recursive-nix"
#   ];
#
# Usage:
#   nix-build nix/rfc92/build-stack-project.nix -A default
#
{ pkgs ? import <nixpkgs> { } }:

let
  lib = pkgs.lib;

  # For testing, use the with-extra-dep fixture
  testSrc = ../../tests/fixtures/with-extra-dep;
  testLockFile = testSrc + "/stack.yaml.lock";
  testStackYaml = testSrc + "/stack.yaml";

  # Parse lock file at eval time (it's a local file)
  parseLock = import ../parse-lock.nix { inherit (pkgs) runCommand yq-go; };
  lockData = parseLock { lockFile = testLockFile; };

  # Parse stack.yaml for packages list (also local)
  stackConfigJson = pkgs.runCommand "stack-config.json"
    { nativeBuildInputs = [ pkgs.yq-go ]; }
    ''
      yq -o=json '{"packages": (.packages // ["."]), "allowNewer": (.["allow-newer"] // false), "allowNewerDeps": (.["allow-newer-deps"] // [])}' < ${testStackYaml} > $out
    '';

  # Fetch the snapshot YAML (FOD - hash known from lock file)
  snapshotYaml = pkgs.fetchurl {
    url = lockData.snapshot.url;
    sha256 = lockData.snapshot.sha256;
  };

  # Fetch tree blobs for extra-deps (FODs - hashes known from lock file)
  extraDepTreeBlobs = map (pkg: {
    inherit (pkg) name version;
    treeBlob = builtins.fetchurl {
      url = "https://casa.stackage.org/${pkg.treeSha256}";
      sha256 = pkg.treeSha256;
    };
  }) lockData.packages;

  # JSON file with extra-deps info for the planner
  extraDepsJson = pkgs.writeText "extra-deps.json" (builtins.toJSON (
    map (pkg: {
      inherit (pkg) name version;
      treeBlobPath = pkg.treeBlob;
    }) extraDepTreeBlobs
  ));

  # The planner derivation - produces a .drv file that builds the project
  planner = pkgs.stdenv.mkDerivation {
    name = "stack-project-build.drv";

    __contentAddressed = true;
    outputHashMode = "text";
    outputHashAlgo = "sha256";

    nativeBuildInputs = [ pkgs.nix pkgs.jq pkgs.yq-go pkgs.python3 ];

    requiredSystemFeatures = [ "recursive-nix" ];

    # Inputs
    inherit snapshotYaml extraDepsJson stackConfigJson;
    projectSrc = testSrc;
    nixpkgsPath = pkgs.path;
    pantryTreeParser = ../parse-pantry-tree.py;

    # Pass the actual bash binary path (not the .drv)
    bashBin = "${pkgs.bash}/bin/bash";

    # For future use: pass paths to dependencies using unsafeDiscardOutputDependency
    ghcDrv = builtins.unsafeDiscardOutputDependency pkgs.ghc.drvPath;
    coreutilsDrv = builtins.unsafeDiscardOutputDependency pkgs.coreutils.drvPath;

    buildCommand = ''
      export NIX_CONFIG='extra-experimental-features = nix-command ca-derivations dynamic-derivations'

      echo "=== RFC 92 Stack Project Planner ==="
      echo "Snapshot: $snapshotYaml"
      echo "Extra deps: $extraDepsJson"
      echo "Project: $projectSrc"

      # Parse snapshot YAML to JSON
      yq -o=json < "$snapshotYaml" > snapshot.json
      numPackages=$(jq '.packages | length' snapshot.json)
      echo "Parsed snapshot, found $numPackages packages"

      # Parse extra-deps tree blobs and collect file hashes
      echo "Parsing extra-dep tree blobs..."
      mkdir -p tree-manifests
      allFileHashes=""
      for entry in $(jq -r '.[] | @base64' "$extraDepsJson"); do
        name=$(echo "$entry" | base64 -d | jq -r '.name')
        treeBlobPath=$(echo "$entry" | base64 -d | jq -r '.treeBlobPath')
        echo "  Parsing tree blob for $name"
        python3 "$pantryTreeParser" < "$treeBlobPath" > "tree-manifests/$name.json"

        # Collect all file hashes for this package
        fileHashes=$(jq -r '.[].sha256' "tree-manifests/$name.json" | tr '\n' ' ')
        allFileHashes="$allFileHashes $fileHashes"
      done

      # Count unique file blobs needed
      numBlobs=$(echo $allFileHashes | tr ' ' '\n' | sort -u | wc -l)
      echo "Need to fetch $numBlobs unique file blobs from Casa"

      # For now, generate a placeholder that shows we parsed everything
      # TODO: Generate FODs for each file blob, then a build derivation

      # Generate a Nix expression
      # NOTE: The derivation name MUST match the planner name (without .drv)
      cat > build.nix << 'NIXEOF'
      builtins.derivation {
        name = "stack-project-build";
        system = "x86_64-linux";
        builder = "/bin/sh";
        args = [ "-c" "echo 'RFC 92 build: NUMPACKAGES packages, NUMBLOBS blobs' > $out" ];
      }
      NIXEOF
      # Substitute the values
      sed -i "s/NUMPACKAGES/$numPackages/g; s/NUMBLOBS/$numBlobs/g" build.nix

      echo "Generated Nix expression:"
      cat build.nix

      # Instantiate to get the .drv
      drvPath=$(nix-instantiate build.nix)
      echo "Instantiated: $drvPath"

      # Output the .drv content
      cat "$drvPath" > $out

      echo "=== Planner complete ==="
    '';
  };

  # Reference the dynamic output
  dynamicBuild = builtins.outputOf planner.outPath "out";

  # Wrapper to trigger the build chain
  wrapper = pkgs.runCommand "stack-project-result" { } ''
    cat ${dynamicBuild} > $out
  '';

in
{
  inherit planner wrapper;

  # For debugging
  inherit snapshotYaml extraDepTreeBlobs lockData;

  # Main entry point
  default = wrapper;
}
