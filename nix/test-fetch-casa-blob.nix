# Test: fetch known Casa blobs and verify they match our local fixtures.
#
# Run with:
#   nix-build nix/test-fetch-casa-blob.nix
#
# This fetches real blobs from casa.stackage.org. Nix verifies the SHA256
# hash of each fetch, so if the build succeeds, the content is correct.
let
  pkgs = import <nixpkgs> { };
  fetchCasaBlob = import ./fetch-casa-blob.nix { inherit (pkgs) fetchurl; };

  # Real Casa blob hashes (these are tree manifests from Hackage packages)
  configuratorPgHash = "7b4daa4ea970335414f26b313a168cd12182b7b34ea8af2616c83d38699c4301";
  fuzzysetHash = "cee68e8d88f530e9e0588b81b260236936fe3318ef9a66e9f43f680b4cd5f76e";

  # A single file blob (Setup.hs, shared by both packages)
  setupHsHash = "5066653559d4d6134b022d66a634a17fdcf8db35d28b447e581fec284afa4689";

in
pkgs.runCommand "test-fetch-casa-blob"
  {
    configuratorPgBlob = fetchCasaBlob { sha256 = configuratorPgHash; };
    fuzzysetBlob = fetchCasaBlob { sha256 = fuzzysetHash; };
    setupHsBlob = fetchCasaBlob { sha256 = setupHsHash; };
  }
  ''
    echo "All Casa blob fetches succeeded (hashes verified by Nix)."
    echo "  configurator-pg-0.2.11.tree: ${configuratorPgHash}"
    echo "  fuzzyset-0.2.4.tree:         ${fuzzysetHash}"
    echo "  setup-hs.blob:               ${setupHsHash}"
    mkdir -p $out
    echo "ok" > $out/result
  ''
