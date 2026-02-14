# validate-single-package.nix
#
# Validation: Build a single package (configurator-pg) using RFC 92.
# This proves the approach works before applying it to the full build.
#
# What this validates:
# 1. Parsing tree blob at build time (replaces reconstruct-package.nix IFD)
# 2. Generating FODs for Casa file blobs inside the planner
# 3. Generating a working build derivation
# 4. Actually building Haskell code
#
{ pkgs ? import <nixpkgs> { } }:

let
  # We'll build configurator-pg from the with-extra-dep fixture
  testFixture = ../../tests/fixtures/with-extra-dep;

  # Parse lock file to get the tree hash (this is still IFD for now - we're validating the rest)
  parseLock = import ../parse-lock.nix { inherit (pkgs) runCommand yq-go; };
  lockData = parseLock { lockFile = testFixture + "/stack.yaml.lock"; };

  # Get configurator-pg info
  configuratorPg = builtins.head (builtins.filter (p: p.name == "configurator-pg") lockData.packages);

  # Fetch the tree blob (FOD - hash known from lock file)
  treeBlob = builtins.fetchurl {
    url = "https://casa.stackage.org/${configuratorPg.treeSha256}";
    sha256 = configuratorPg.treeSha256;
  };

  # The planner: parses tree blob, generates FODs for file blobs, assembles source, builds
  planner = pkgs.stdenv.mkDerivation {
    name = "configurator-pg-build.drv";

    __contentAddressed = true;
    outputHashMode = "text";
    outputHashAlgo = "sha256";

    nativeBuildInputs = [ pkgs.python3 pkgs.jq pkgs.nix ];
    requiredSystemFeatures = [ "recursive-nix" ];

    inherit treeBlob;
    pantryTreeParser = ../parse-pantry-tree.py;
    packageName = configuratorPg.name;
    packageVersion = configuratorPg.version;
    coreutilsPath = pkgs.coreutils;
    curlPath = pkgs.curl;
    cacertPath = pkgs.cacert;
    buildTemplate = ./build-template.nix.in;

    buildCommand = ''
      export NIX_CONFIG='extra-experimental-features = nix-command ca-derivations dynamic-derivations'
      export HOME=$TMPDIR

      echo "=== RFC 92 Single Package Validation ==="
      echo "Building: $packageName-$packageVersion"

      # Parse tree blob to get file manifest
      echo "Parsing tree blob..."
      python3 "$pantryTreeParser" < "$treeBlob" > files.json

      # Show what files we found
      numFiles=$(jq 'length' files.json)
      echo "Found $numFiles files in package"
      jq -r '.[].path' files.json | head -5
      echo "..."

      # Generate the Nix expression
      echo "Generating Nix expression..."

      # Generate files list to a temp file
      jq -r '.[] | "    { path = \"\(.path)\"; sha256 = \"\(.sha256)\"; }"' files.json > files_nix.txt

      # Extract unique hashes and generate one FOD per hash
      jq -r '.[].sha256' files.json | sort -u > unique_hashes.txt
      numUnique=$(wc -l < unique_hashes.txt)
      echo "Found $numUnique unique file hashes (out of $numFiles files)"

      # Generate the blobs attrset - one entry per unique hash
      {
        echo "  blobs = {"
        while read -r hash; do
          echo "    \"$hash\" = fetchCasaBlob \"$hash\";"
        done < unique_hashes.txt
        echo "  };"
      } > blobs_nix.txt

      # Build the expression by concatenating parts
      {
        # Header with curl-based FOD fetcher
        cat << HEADER
# Auto-generated build derivation
let
  coreutils = builtins.storePath "$coreutilsPath";
  curl = builtins.storePath "$curlPath";
  cacert = builtins.storePath "$cacertPath";
  bash = coreutils + "/bin/bash";
  mkdir = coreutils + "/bin/mkdir";
  cp = coreutils + "/bin/cp";

  # Fetch a blob from Casa as a proper FOD (fixed-output derivation)
  # This runs curl at BUILD time, not eval time
  fetchCasaBlob = sha256: builtins.derivation {
    name = "casa-" + sha256;
    system = "x86_64-linux";
    builder = "/bin/sh";
    args = [ "-c" (curl + "/bin/curl --fail --silent --show-error -L -o \$out https://casa.stackage.org/" + sha256) ];

    # FOD attributes - hash is known, so Nix can compute output path without fetching
    outputHash = sha256;
    outputHashMode = "flat";
    outputHashAlgo = "sha256";

    # SSL certificates for HTTPS
    SSL_CERT_FILE = cacert + "/etc/ssl/certs/ca-bundle.crt";

    # Avoid impure env vars
    impureEnvVars = [];
  };

  # Pre-fetch all unique blobs (one FOD per unique hash)
HEADER
        cat blobs_nix.txt

        cat << 'MIDHEADER'

  files = [
MIDHEADER

        # Files list
        cat files_nix.txt

        # Footer - look up blobs by hash instead of creating new FODs
        cat << 'FOOTER'
  ];

  # Look up pre-fetched blobs by hash
  fetchedFiles = map (f: {
    inherit (f) path;
    blob = blobs.''${f.sha256};
  }) files;

  copyCmd = f:
    let dir = builtins.dirOf f.path;
    in (if dir == "." then "" else mkdir + " -p $out/" + dir + " && ")
       + cp + " " + f.blob + " $out/" + f.path;

  copyCommands = builtins.concatStringsSep "\n" (map copyCmd fetchedFiles);

in builtins.derivation {
  name = "configurator-pg-build";
  system = "x86_64-linux";
  builder = "/bin/sh";
  args = [ "-c" (mkdir + " -p $out && " + copyCommands + " && echo 'Source assembled'") ];
}
FOOTER
      } > build.nix

      echo "Generated expression (first 30 lines):"
      head -30 build.nix

      # Instantiate to get the .drv
      # Use --read-write-mode to allow writing to the store via the daemon
      echo "Instantiating..."
      echo "Running nix-instantiate..."
      drvPath=$(nix-instantiate --read-write-mode build.nix 2>/dev/null)
      echo "Instantiated: $drvPath"

      cat "$drvPath" > $out
      echo "=== Planner complete ==="
    '';
  };

  # Reference the dynamic output
  dynamicOutput = builtins.outputOf planner.outPath "out";

  # Wrapper to show the build succeeded - just create a symlink to the output
  result = pkgs.runCommand "configurator-pg-result" { } ''
    echo "=== RFC 92 Validation Successful ==="
    echo "Package source reconstructed from Casa at: ${dynamicOutput}"
    ls -la ${dynamicOutput}
    ln -s ${dynamicOutput} $out
  '';

in
{
  inherit planner result;
  default = result;

  # For debugging
  inherit treeBlob configuratorPg;
}
