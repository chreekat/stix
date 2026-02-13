# Edge case tests for parse-lock.nix
#
# Run with: nix-instantiate --eval nix/tests/parse-lock-edge-cases-test.nix --strict

let
  parseLock = import ../parse-lock.nix;

  lockData = parseLock {
    lockFile = ./fixtures/edge-cases-lock.json;
  };

  assertEq =
    name: expected: actual:
    if expected == actual then
      true
    else
      builtins.throw "FAIL: ${name}\n  expected: ${builtins.toJSON expected}\n  actual:   ${builtins.toJSON actual}";

  # ---------------------------------------------------------------
  # postgresql-simple: multiple hyphens in name
  # ---------------------------------------------------------------

  pkg0 = builtins.elemAt lockData.packages 0;

  postgresqlSimpleTests = [
    (assertEq "postgresql-simple name" "postgresql-simple" pkg0.name)

    (assertEq "postgresql-simple version" "0.7.0.0" pkg0.version)
  ];

  # ---------------------------------------------------------------
  # base64: name contains digits (but doesn't start with one)
  # ---------------------------------------------------------------

  pkg1 = builtins.elemAt lockData.packages 1;

  base64Tests = [
    (assertEq "base64 name" "base64" pkg1.name)

    (assertEq "base64 version" "0.4.2.4" pkg1.version)
  ];

  # ---------------------------------------------------------------
  # Empty packages list
  # ---------------------------------------------------------------

  emptyLock = parseLock {
    lockFile = ./fixtures/empty-packages-lock.json;
  };

  emptyPackagesTests = [
    (assertEq "empty packages" [ ] emptyLock.packages)

    (assertEq "snapshot still parsed" "https://example.com/snapshot.yaml" emptyLock.snapshot.url)
  ];

  allTests = postgresqlSimpleTests ++ base64Tests ++ emptyPackagesTests;

in
builtins.all (x: x) allTests
