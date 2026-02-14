# Test suite for parse-lock.nix
#
# Run with: nix-build nix/tests/parse-lock-test.nix
# (requires IFD to run yq for YAML parsing)
#
# Uses assert expressions - if any assertion fails, Nix will error out
# with a message showing which assertion failed.

let
  pkgs = import <nixpkgs> { };

  parseLock = pkgs.callPackage ../parse-lock.nix { };

  # Test fixture
  lockData = parseLock {
    lockFile = ./fixtures/minimal-lock.yaml;
  };

  # Helper: check equality with a descriptive error
  assertEq =
    name: expected: actual:
    if expected == actual then
      true
    else
      builtins.throw "FAIL: ${name}\n  expected: ${builtins.toJSON expected}\n  actual:   ${builtins.toJSON actual}";

  # ---------------------------------------------------------------
  # Snapshot tests
  # ---------------------------------------------------------------

  snapshotTests = [
    (assertEq "snapshot.url"
      "https://raw.githubusercontent.com/commercialhaskell/stackage-snapshots/master/lts/22/44.yaml"
      lockData.snapshot.url
    )

    (assertEq "snapshot.sha256" "238fa745b64f91184f9aa518fe04bdde6552533d169b0da5256670df83a0f1a9"
      lockData.snapshot.sha256
    )

    (assertEq "snapshot.size" 721141 lockData.snapshot.size)
  ];

  # ---------------------------------------------------------------
  # Package count test
  # ---------------------------------------------------------------

  packageCountTests = [
    (assertEq "packages count" 2 (builtins.length lockData.packages))
  ];

  # ---------------------------------------------------------------
  # configurator-pg package tests (has hyphen in name)
  # ---------------------------------------------------------------

  pkg0 = builtins.elemAt lockData.packages 0;

  configuratorPgTests = [
    (assertEq "pkg0.name" "configurator-pg" pkg0.name)

    (assertEq "pkg0.version" "0.2.11" pkg0.version)

    (assertEq "pkg0.cabalSha256" "de0c56386591e85159436b0af04a8f15a4f4e156354e99709676c2c2ee959505"
      pkg0.cabalSha256
    )

    (assertEq "pkg0.cabalSize" 2850 pkg0.cabalSize)

    (assertEq "pkg0.treeSha256" "7b4daa4ea970335414f26b313a168cd12182b7b34ea8af2616c83d38699c4301"
      pkg0.treeSha256
    )

    (assertEq "pkg0.treeSize" 2527 pkg0.treeSize)
  ];

  # ---------------------------------------------------------------
  # fuzzyset package tests (simple name, no hyphen)
  # ---------------------------------------------------------------

  pkg1 = builtins.elemAt lockData.packages 1;

  fuzzysetTests = [
    (assertEq "pkg1.name" "fuzzyset" pkg1.name)

    (assertEq "pkg1.version" "0.2.4" pkg1.version)

    (assertEq "pkg1.cabalSha256" "4f4c5cfe99c316d04ae6ea9c3b5d7dc5aacd16db75f7fbfe9c56ec0cf8ae3b5c"
      pkg1.cabalSha256
    )

    (assertEq "pkg1.cabalSize" 1618 pkg1.cabalSize)

    (assertEq "pkg1.treeSha256" "cee68e8d88f530e9e0588b81b260236936fe3318ef9a66e9f43f680b4cd5f76e"
      pkg1.treeSha256
    )

    (assertEq "pkg1.treeSize" 581 pkg1.treeSize)
  ];

  # ---------------------------------------------------------------
  # Run all tests
  # ---------------------------------------------------------------

  allTests = snapshotTests ++ packageCountTests ++ configuratorPgTests ++ fuzzysetTests;

  allPassed = builtins.all (x: x) allTests;

in
# Create a derivation that only succeeds if all tests pass
pkgs.runCommand "parse-lock-tests" { } ''
  ${if allPassed then "" else builtins.throw "Tests failed"}
  echo "All parse-lock tests passed!" > $out
''
