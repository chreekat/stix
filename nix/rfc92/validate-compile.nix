# validate-compile.nix
#
# Extended validation: Pass GHC to a dynamic derivation and compile.
#
{ pkgs ? import <nixpkgs> { } }:

let
  # We'll build configurator-pg from the with-extra-dep fixture
  testFixture = ../../tests/fixtures/with-extra-dep;

  # Parse lock file to get the tree hash
  parseLock = import ../parse-lock.nix { inherit (pkgs) runCommand yq-go; };
  lockData = parseLock { lockFile = testFixture + "/stack.yaml.lock"; };

  # Get configurator-pg info
  configuratorPg = builtins.head (builtins.filter (p: p.name == "configurator-pg") lockData.packages);

  # Fetch the tree blob (FOD - hash known from lock file)
  treeBlob = builtins.fetchurl {
    url = "https://casa.stackage.org/${configuratorPg.treeSha256}";
    sha256 = configuratorPg.treeSha256;
  };

  # GHC with packages needed for configurator-pg
  ghcWithPackages = pkgs.haskellPackages.ghcWithPackages (ps: with ps; [
    megaparsec
    scientific
    text
    protolude
  ]);

  # The planner
  planner = pkgs.stdenv.mkDerivation {
    name = "configurator-pg-compiled.drv";

    __contentAddressed = true;
    outputHashMode = "text";
    outputHashAlgo = "sha256";

    nativeBuildInputs = [ pkgs.python3 pkgs.jq pkgs.nix ];
    requiredSystemFeatures = [ "recursive-nix" ];

    inherit treeBlob;
    pantryTreeParser = ../parse-pantry-tree.py;
    compileTemplate = ./compile-template.nix.in;
    packageName = configuratorPg.name;
    packageVersion = configuratorPg.version;

    # Store paths for the generated derivation
    coreutilsStore = pkgs.coreutils;
    curlStore = pkgs.curl;
    cacertStore = pkgs.cacert;
    ghcStore = ghcWithPackages;
    bashStore = pkgs.bash;

    buildCommand = ''
      export NIX_CONFIG='extra-experimental-features = nix-command ca-derivations dynamic-derivations'
      export HOME=$TMPDIR

      echo "=== RFC 92 Compile Validation ==="
      echo "Building: $packageName-$packageVersion"

      # Parse tree blob
      python3 "$pantryTreeParser" < "$treeBlob" > files.json
      numFiles=$(jq 'length' files.json)
      echo "Found $numFiles files in package"

      # Generate files list
      jq -r '.[] | "    { path = \"\(.path)\"; sha256 = \"\(.sha256)\"; }"' files.json > files_nix.txt

      # Get unique hashes
      jq -r '.[].sha256' files.json | sort -u > unique_hashes.txt
      numUnique=$(wc -l < unique_hashes.txt)
      echo "Found $numUnique unique file hashes"

      # Generate blobs attrset
      {
        echo "  blobs = {"
        while read -r hash; do
          echo "    \"$hash\" = fetchCasaBlob \"$hash\";"
        done < unique_hashes.txt
        echo "  };"
      } > blobs_nix.txt

      # Build the expression from template
      cp "$compileTemplate" build.nix

      # Substitute placeholders
      sed -i "s|@COREUTILS@|$coreutilsStore|g" build.nix
      sed -i "s|@CURL@|$curlStore|g" build.nix
      sed -i "s|@CACERT@|$cacertStore|g" build.nix
      sed -i "s|@GHC@|$ghcStore|g" build.nix
      sed -i "s|@BASH@|$bashStore|g" build.nix

      # Insert blobs and files
      sed -i '/@BLOBS@/r blobs_nix.txt' build.nix
      sed -i '/@BLOBS@/d' build.nix
      sed -i '/@FILES@/r files_nix.txt' build.nix
      sed -i '/@FILES@/d' build.nix

      echo "Generated expression (last 30 lines):"
      tail -30 build.nix

      # Instantiate
      echo "Instantiating..."
      if ! drvPath=$(nix-instantiate --read-write-mode build.nix 2>&1); then
        echo "nix-instantiate failed:"
        echo "$drvPath"
        exit 1
      fi
      # Filter out warning
      drvPath=$(echo "$drvPath" | grep -v "^warning:" | tail -1)
      echo "Instantiated: $drvPath"

      cat "$drvPath" > $out
      echo "=== Planner complete ==="
    '';
  };

  dynamicOutput = builtins.outputOf planner.outPath "out";

  result = pkgs.runCommand "configurator-pg-compiled-result" { } ''
    echo "=== RFC 92 Compile Validation ==="
    echo "Built package at: ${dynamicOutput}"
    ls -la ${dynamicOutput}
    if [ -d ${dynamicOutput}/lib ]; then
      echo "Library installed:"
      find ${dynamicOutput}/lib -type f | head -10
    fi
    ln -s ${dynamicOutput} $out
  '';

in
{
  inherit planner result;
  default = result;
  inherit treeBlob configuratorPg ghcWithPackages;
}
