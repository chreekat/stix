# data-planner.nix
#
# RFC 92 "data planner" - replaces IFD with build-time parsing.
#
# This derivation does all the parsing work that currently happens via IFD:
# - Parse lock file (replaces parse-lock.nix IFD)
# - Parse snapshot YAML (replaces parse-snapshot.nix IFD)
# - Parse tree blobs (replaces reconstruct-package.nix IFD)
# - Run cabal2nix (replaces extract-cabal-deps.nix IFD)
#
# Output: A directory containing JSON files with all parsed data
#
# This is Phase 1 of the RFC 92 approach. Phase 2 uses this data
# to generate the actual build derivation.
#
{ pkgs }:

{
  lockFile,
  snapshotYaml,
  extraDepTreeBlobs,  # list of { name, version, treeBlob }
  projectSrc,
}:

pkgs.stdenv.mkDerivation {
  name = "stack-project-data.drv";

  # Content-addressed output for RFC 92
  __contentAddressed = true;
  outputHashMode = "text";
  outputHashAlgo = "sha256";

  nativeBuildInputs = with pkgs; [
    yq-go
    jq
    python3
    cabal2nix
    nix
  ];

  requiredSystemFeatures = [ "recursive-nix" ];

  inherit lockFile snapshotYaml projectSrc;

  # Pass tree blobs as a JSON file
  treeBlobsJson = pkgs.writeText "tree-blobs.json" (builtins.toJSON extraDepTreeBlobs);

  pantryTreeParser = ../parse-pantry-tree.py;

  buildCommand = ''
    export NIX_CONFIG='extra-experimental-features = nix-command ca-derivations dynamic-derivations'

    mkdir -p $out/{snapshot,extra-deps,local-packages}

    echo "=== Phase 1: Data Extraction ==="

    # 1. Parse lock file
    echo "Parsing lock file..."
    yq -o=json < "$lockFile" > $out/lock.json

    # 2. Parse snapshot YAML
    echo "Parsing snapshot YAML..."
    yq -o=json < "$snapshotYaml" > $out/snapshot/raw.json

    # Extract just the package list with parsed hackage strings
    jq '[.packages[] | {
      hackage: .hackage,
      pantryTree: ."pantry-tree"
    }]' $out/snapshot/raw.json > $out/snapshot/packages.json

    # Extract compiler info
    jq '{
      compiler: (.resolver.compiler // .compiler // "ghc-unknown"),
      flags: (.flags // {}),
      hidden: (.hidden // {})
    }' $out/snapshot/raw.json > $out/snapshot/meta.json

    numSnapshotPkgs=$(jq 'length' $out/snapshot/packages.json)
    echo "  Found $numSnapshotPkgs snapshot packages"

    # 3. Parse extra-dep tree blobs
    echo "Parsing extra-dep tree blobs..."
    for entry in $(jq -r '.[] | @base64' "$treeBlobsJson"); do
      name=$(echo "$entry" | base64 -d | jq -r '.name')
      version=$(echo "$entry" | base64 -d | jq -r '.version')
      treeBlobPath=$(echo "$entry" | base64 -d | jq -r '.treeBlob')

      echo "  Parsing $name-$version..."
      mkdir -p "$out/extra-deps/$name"

      # Parse tree blob to get file manifest
      python3 "$pantryTreeParser" < "$treeBlobPath" > "$out/extra-deps/$name/files.json"

      # Save metadata
      echo "$entry" | base64 -d | jq '{name, version}' > "$out/extra-deps/$name/meta.json"
    done

    # 4. For local packages, find cabal files and extract info
    echo "Analyzing local packages..."
    if [ -d "$projectSrc" ]; then
      for cabalFile in $(find "$projectSrc" -name "*.cabal" -type f 2>/dev/null); do
        pkgDir=$(dirname "$cabalFile")
        pkgName=$(basename "$cabalFile" .cabal)

        echo "  Running cabal2nix on $pkgName..."
        mkdir -p "$out/local-packages/$pkgName"

        # Run cabal2nix and save the output
        cabal2nix "$pkgDir" > "$out/local-packages/$pkgName/package.nix" 2>/dev/null || true

        # Extract just the dependency info using a simple approach
        # (The full extraction happens in Phase 2)
        echo "{\"name\": \"$pkgName\", \"src\": \"$pkgDir\"}" > "$out/local-packages/$pkgName/meta.json"
      done
    fi

    echo "=== Data extraction complete ==="
    echo "Output: $out"

    # For RFC 92, we need to output a .drv file
    # For now, output a placeholder that shows what we extracted
    cat > placeholder.nix << NIXEOF
    builtins.derivation {
      name = "stack-project-data";
      system = "x86_64-linux";
      builder = "/bin/sh";
      args = [ "-c" "echo 'Data extracted: $numSnapshotPkgs snapshot packages' > \\\$out" ];
    }
    NIXEOF

    drvPath=$(nix-instantiate placeholder.nix)
    cat "$drvPath" > $out
  '';
}
