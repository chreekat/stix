# Test suite for buildStackProjectFromLock
#
# Run with: nix-build nix/tests/build-stack-project-test.nix
# (This requires network access to fetch from Casa and build dependencies)
#
# Tests that we can build a real stack project with extra-deps from Casa.

let
  pkgs = import <nixpkgs> { };

  buildStackProjectFromLock = pkgs.callPackage ../build-stack-project-from-lock.nix { };

  # Build the with-extra-dep test fixture
  # This project depends on configurator-pg which is an extra-dep
  # Returns an attrset of packages (in this case, just one)
  builtPackages = buildStackProjectFromLock {
    src = ../../tests/fixtures/with-extra-dep;
    lockFile = ../../tests/fixtures/with-extra-dep/stack.yaml.lock;
  };

  # Get the single package from the attrset
  withExtraDepProject = builtPackages.with-extra-dep;

  # Test derivation that verifies the build succeeded
  testDrv = pkgs.runCommand "test-build-stack-project" { } ''
    set -euo pipefail

    echo "=== Testing buildStackProjectFromLock ==="

    # Test 1: Check that the executable exists
    echo "Test 1: Checking executable exists..."
    test -f "${withExtraDepProject}/bin/with-extra-dep" || (echo "FAIL: missing executable"; exit 1)
    echo "  PASS: Executable exists"

    # Test 2: Check that the executable runs
    echo "Test 2: Checking executable runs..."
    OUTPUT=$(${withExtraDepProject}/bin/with-extra-dep)
    if [ "$OUTPUT" != "Hello from with-extra-dep!" ]; then
      echo "FAIL: unexpected output: $OUTPUT"
      exit 1
    fi
    echo "  PASS: Executable runs correctly"

    echo ""
    echo "=== All tests passed! ==="
    mkdir -p $out
    echo "success" > $out/result
  '';

in
testDrv
