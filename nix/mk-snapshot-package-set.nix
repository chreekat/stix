# mk-snapshot-package-set.nix
#    :: { lib, callPackage, haskell, fetchurl }
#    -> { snapshotYaml :: Path
#       , extraDeps :: [ { name, version, treeSha256, ... } ]?
#       }
#    -> HaskellPackageSet
#
# Create a Haskell package set from a Stackage snapshot.
#
# This uses a TWO-PHASE approach to avoid infinite recursion:
#
# Phase 1: Extract dependencies from all packages OUTSIDE the overlay
#   - Reconstruct package sources from Casa
#   - Run cabal2nix on each package
#   - Capture dependency names as strings (not derivations)
#   This uses IFD, but doesn't trigger overlay evaluation.
#
# Phase 2: Create the package set with EXPLICIT dependencies
#   - Build an overlay using callPackage with generated functions
#   - Dependencies are resolved lazily via the scope
#   - No callCabal2nix inside the overlay = no recursion
#
# IFD USAGE (to be eliminated with RFC 92):
# - parseSnapshot uses IFD (yq + builtins.readFile)
# - reconstructPackage uses IFD (parse-pantry-tree + builtins.readFile)
# - extractCabalDeps uses IFD (cabal2nix + import)
#
{
  lib,
  callPackage,
  haskell,
  haskellPackages,
}:

{
  snapshotYaml,
  extraDeps ? [ ],
}:

let
  parseSnapshot = callPackage ./parse-snapshot.nix { };
  reconstructPackage = callPackage ./reconstruct-package.nix { };
  extractCabalDeps = callPackage ./extract-cabal-deps.nix { };

  snapshot = parseSnapshot { inherit snapshotYaml; };

  # Merge snapshot packages with extra-deps (extra-deps override by name)
  snapshotByName = lib.listToAttrs (map (pkg: lib.nameValuePair pkg.name pkg) snapshot.packages);
  finalByName =
    snapshotByName // lib.listToAttrs (map (pkg: lib.nameValuePair pkg.name pkg) extraDeps);
  finalPackages = lib.attrValues finalByName;

  # Get the appropriate GHC from nixpkgs
  ghcAttr =
    let
      parts = lib.splitString "." snapshot.ghcVersion;
      major = lib.elemAt parts 0;
      minor = lib.elemAt parts 1;
    in
    "ghc${major}${minor}";

  baseHaskellPackages =
    if haskell.packages ? ${ghcAttr} then
      haskell.packages.${ghcAttr}
    else
      builtins.trace "Warning: GHC ${ghcAttr} not found, using default" haskellPackages;

  # =========================================================================
  # PHASE 1: Reconstruct sources and extract dependencies (uses IFD)
  # =========================================================================

  # Reconstruct all package sources from Casa
  packageSources = lib.listToAttrs (
    map (pkg: {
      name = pkg.name;
      value = reconstructPackage {
        treeSha256 = pkg.treeSha256;
        name = "${pkg.name}-${pkg.version}-src";
      };
    }) finalPackages
  );

  # Extract dependency information from each package source
  # This happens OUTSIDE the overlay - IFD runs here, but doesn't
  # trigger overlay package evaluation
  packageDeps = lib.mapAttrs (name: src: extractCabalDeps { inherit src name; }) packageSources;

  # =========================================================================
  # PHASE 2: Create overlay with explicit dependencies (no IFD)
  # =========================================================================

  # Create a package function that can be called with callPackage
  # This mimics the structure in hackage-packages.nix
  mkPackageFunction =
    depInfo:
    let
      allDepNames = depInfo.libraryHaskellDepends ++ depInfo.executableHaskellDepends;
      funcArgs = lib.genAttrs allDepNames (_: true) // {
        mkDerivation = true;
      };
    in
    {
      __functionArgs = funcArgs;
      __functor =
        _: args:
        args.mkDerivation {
          pname = depInfo.pname;
          version = depInfo.version;
          src = depInfo.src;
          libraryHaskellDepends = lib.filter (x: x != null) (
            map (n: args.${n} or null) depInfo.libraryHaskellDepends
          );
          executableHaskellDepends = lib.filter (x: x != null) (
            map (n: args.${n} or null) depInfo.executableHaskellDepends
          );
          doCheck = false;
          license = lib.licenses.bsd3;
        };
    };

  # Create overlay that overrides all snapshot packages
  snapshotOverlay =
    hfinal: hprev:
    lib.mapAttrs (name: depInfo: hprev.callPackage (mkPackageFunction depInfo) { }) packageDeps;

  # Apply the overlay
  snapshotPackageSet = baseHaskellPackages.override { overrides = snapshotOverlay; };

in
snapshotPackageSet
