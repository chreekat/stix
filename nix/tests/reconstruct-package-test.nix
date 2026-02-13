# Test suite for reconstructPackage
#
# Run with: nix-build nix/tests/reconstruct-package-test.nix
# (This requires network access to fetch from Casa)
#
# Tests that we can reconstruct a real Hackage package from Casa blobs.

let
  pkgs = import <nixpkgs> { };

  reconstructPackage = import ../reconstruct-package.nix { inherit pkgs; };

  # Use configurator-pg-0.2.11 as our test case
  # Tree hash from our test fixtures
  configuratorPgTreeHash = "7b4daa4ea970335414f26b313a168cd12182b7b34ea8af2616c83d38699c4301";

  # Reconstruct the package
  src = reconstructPackage {
    treeSha256 = configuratorPgTreeHash;
    name = "configurator-pg-0.2.11";
  };

  # Test derivation that verifies the reconstructed source
  testDrv = pkgs.runCommand "test-reconstruct-package" { } ''
    set -euo pipefail

    echo "=== Testing reconstructed configurator-pg-0.2.11 ==="

    # Test 1: Check that expected files exist
    echo "Test 1: Checking expected files exist..."
    test -f "${src}/configurator-pg.cabal" || (echo "FAIL: missing .cabal file"; exit 1)
    test -f "${src}/Setup.hs" || (echo "FAIL: missing Setup.hs"; exit 1)
    test -f "${src}/LICENSE" || (echo "FAIL: missing LICENSE"; exit 1)
    test -f "${src}/README.md" || (echo "FAIL: missing README.md"; exit 1)
    test -f "${src}/src/Data/Configurator.hs" || (echo "FAIL: missing src/Data/Configurator.hs"; exit 1)
    echo "  PASS: All expected files exist"

    # Test 2: Check file count (should be 36 files)
    echo "Test 2: Checking file count..."
    FILE_COUNT=$(find "${src}" -type f | wc -l)
    if [ "$FILE_COUNT" -ne 36 ]; then
      echo "FAIL: expected 36 files, got $FILE_COUNT"
      exit 1
    fi
    echo "  PASS: File count is 36"

    # Test 3: Verify Setup.hs content by SHA256
    echo "Test 3: Verifying Setup.hs SHA256..."
    SETUP_SHA=$(sha256sum "${src}/Setup.hs" | cut -d' ' -f1)
    EXPECTED_SHA="5066653559d4d6134b022d66a634a17fdcf8db35d28b447e581fec284afa4689"
    if [ "$SETUP_SHA" != "$EXPECTED_SHA" ]; then
      echo "FAIL: Setup.hs SHA256 mismatch"
      echo "  expected: $EXPECTED_SHA"
      echo "  got:      $SETUP_SHA"
      exit 1
    fi
    echo "  PASS: Setup.hs SHA256 matches"

    # Test 4: Verify .cabal file SHA256
    echo "Test 4: Verifying configurator-pg.cabal SHA256..."
    CABAL_SHA=$(sha256sum "${src}/configurator-pg.cabal" | cut -d' ' -f1)
    EXPECTED_CABAL_SHA="de0c56386591e85159436b0af04a8f15a4f4e156354e99709676c2c2ee959505"
    if [ "$CABAL_SHA" != "$EXPECTED_CABAL_SHA" ]; then
      echo "FAIL: .cabal SHA256 mismatch"
      echo "  expected: $EXPECTED_CABAL_SHA"
      echo "  got:      $CABAL_SHA"
      exit 1
    fi
    echo "  PASS: .cabal SHA256 matches"

    # Test 5: Check subdirectory structure
    echo "Test 5: Checking directory structure..."
    test -d "${src}/src" || (echo "FAIL: missing src/"; exit 1)
    test -d "${src}/src/Data" || (echo "FAIL: missing src/Data/"; exit 1)
    test -d "${src}/tests" || (echo "FAIL: missing tests/"; exit 1)
    test -d "${src}/tests/resources" || (echo "FAIL: missing tests/resources/"; exit 1)
    echo "  PASS: Directory structure correct"

    echo ""
    echo "=== All tests passed! ==="
    mkdir -p $out
    echo "success" > $out/result
  '';

in
testDrv
