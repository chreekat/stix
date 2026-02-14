# mk-snapshot-package-set.nix
#    :: { lib, pkgs, callPackage, haskell, haskellPackages }
#    -> { snapshotYaml :: Path
#       , extraDeps :: [ { name, version, treeSha256, ... } ]?
#       , allowNewerConfig :: { allowNewer :: Bool, allowNewerDeps :: [String] }?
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
  pkgs,
  callPackage,
  haskell,
  haskellPackages,
}:

{
  snapshotYaml,
  extraDeps ? [ ],
  allowNewerConfig ? {
    allowNewer = false;
    allowNewerDeps = [ ];
  },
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

  # Resolve a system dependency name from pkgs
  # Handles common naming differences between cabal and nixpkgs.
  #
  # NOTE: This mapping duplicates logic from cabal2nix's distribution-nixpkgs
  # (specifically Nix.Derivation.fromCabalPackage and related modules).
  # Ideally this would be centralized, but cabal2nix embeds this in Haskell
  # code that's not easily reusable from Nix. Future work: extract cabal2nix's
  # mapping to a data file that both cabal2nix and this code can consume.
  #
  # See: https://github.com/NixOS/cabal2nix/tree/master/src/Distribution/Nixpkgs
  resolveSysDep =
    name:
    let
      # Map cabal names to nixpkgs names/packages where they differ
      nameMap = {
        "z" = pkgs.zlib;
        "pcre" = pkgs.pcre;
        "ssl" = pkgs.openssl;
        "crypto" = pkgs.openssl;
        "pq" = pkgs.libpq;
        "libpq" = pkgs.libpq;
        "sqlite3" = pkgs.sqlite;
        "pthread" = null; # provided by glibc, not a separate package
        "m" = null; # math library, part of glibc
        "rt" = null; # realtime library, part of glibc
        "dl" = null; # dynamic linking, part of glibc
        "c" = null; # libc, always available
        "stdc++" = pkgs.stdenv.cc.cc.lib; # libstdc++
      };
    in
    if nameMap ? ${name} then nameMap.${name} else pkgs.${name} or null;

  # Create a package function that can be called with callPackage
  # This mimics the structure in hackage-packages.nix
  # NOTE: System deps are resolved from pkgs directly, not via callPackage,
  # to avoid name collisions (e.g., "text" exists in both pkgs and haskellPackages)
  mkPackageFunction =
    depInfo:
    let
      haskellDepNames =
        depInfo.libraryHaskellDepends
        ++ depInfo.executableHaskellDepends
        ++ depInfo.setupHaskellDepends;
      toolDepNames = depInfo.libraryToolDepends ++ depInfo.executableToolDepends;
      funcArgs = lib.genAttrs (haskellDepNames ++ toolDepNames) (_: true) // {
        mkDerivation = true;
        pkg-config = true;
      };
      hasPkgconfigDeps =
        depInfo.libraryPkgconfigDepends != [ ] || depInfo.executablePkgconfigDepends != [ ];
      # Some packages need special native tools (e.g., postgresql-libpq-configure needs pg_config)
      allSysDeps = depInfo.librarySystemDepends ++ depInfo.executableSystemDepends;
      needsLibpq = builtins.elem "pq" allSysDeps || builtins.elem "libpq" allSysDeps;
      extraNativeBuildInputs =
        lib.optional hasPkgconfigDeps pkgs.pkg-config ++ lib.optional needsLibpq pkgs.libpq; # provides pg_config
    in
    {
      __functionArgs = funcArgs;
      __functor =
        _: args:
        args.mkDerivation (
          {
            pname = depInfo.pname;
            version = depInfo.version;
            src = depInfo.src;
            libraryHaskellDepends = lib.filter (x: x != null) (
              map (n: args.${n} or null) depInfo.libraryHaskellDepends
            );
            executableHaskellDepends = lib.filter (x: x != null) (
              map (n: args.${n} or null) depInfo.executableHaskellDepends
            );
            # System deps resolved from pkgs, not from haskellPackages scope
            librarySystemDepends = lib.filter (x: x != null) (map resolveSysDep depInfo.librarySystemDepends);
            executableSystemDepends = lib.filter (x: x != null) (
              map resolveSysDep depInfo.executableSystemDepends
            );
            libraryPkgconfigDepends = lib.filter (x: x != null) (
              map resolveSysDep depInfo.libraryPkgconfigDepends
            );
            executablePkgconfigDepends = lib.filter (x: x != null) (
              map resolveSysDep depInfo.executablePkgconfigDepends
            );
            # Build tools (happy, alex, etc.) from haskellPackages
            libraryToolDepends = lib.filter (x: x != null) (
              map (n: args.${n} or null) depInfo.libraryToolDepends
            );
            executableToolDepends = lib.filter (x: x != null) (
              map (n: args.${n} or null) depInfo.executableToolDepends
            );
            # Setup dependencies (for custom Setup.hs, e.g., cabal-doctest)
            setupHaskellDepends = lib.filter (x: x != null) (
              map (n: args.${n} or null) depInfo.setupHaskellDepends
            );
            # Disable tests for snapshot packages:
            # 1. Test dependencies can create cycles (e.g., A's tests depend on B,
            #    B's tests depend on A), causing infinite recursion
            # 2. Stackage snapshots are already tested upstream - we trust their QA
            # 3. Running tests for 3000+ packages would be prohibitively slow
            # Users building local packages can enable tests via overrides if needed.
            doCheck = false;
            # Jailbreak based on stack.yaml's allow-newer config
            # allow-newer: true enables the feature
            # allow-newer-deps: [] means all packages, non-empty means only those listed
            jailbreak =
              allowNewerConfig.allowNewer == true
              && (
                allowNewerConfig.allowNewerDeps == [ ]
                || builtins.elem depInfo.pname allowNewerConfig.allowNewerDeps
              );
            license = lib.licenses.bsd3;
          }
          # Add native build tools when needed (pkg-config, pg_config, etc.)
          // lib.optionalAttrs (extraNativeBuildInputs != [ ]) {
            buildTools = extraNativeBuildInputs;
          }
        );
    };

  # Create overlay that overrides all snapshot packages
  snapshotOverlay =
    hfinal: hprev:
    lib.mapAttrs (name: depInfo: hprev.callPackage (mkPackageFunction depInfo) { }) packageDeps;

  # Fixup overlay for packages that need special handling not captured by cabal2nix
  # (e.g., Configure build-type packages with external dependencies)
  fixupOverlay = hfinal: hprev: {
    # postgresql-libpq-configure has a configure script that needs pg_config and libpq
    postgresql-libpq-configure =
      if hprev ? postgresql-libpq-configure then
        hprev.postgresql-libpq-configure.overrideAttrs (old: {
          buildInputs = (old.buildInputs or [ ]) ++ [ pkgs.libpq ];
          nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [
            pkgs.pkg-config
            pkgs.libpq
          ];
        })
      else
        null;
  };

  # Overlay that marks ALL packages as not broken.
  # This prevents nixpkgs broken marks from blocking builds that work fine with Stack.
  unbreakAllOverlay =
    hfinal: hprev:
    lib.mapAttrs (
      name: pkg:
      if lib.isDerivation pkg then
        pkg.overrideAttrs (old: {
          meta = (old.meta or { }) // {
            broken = false;
          };
        })
      else
        pkg
    ) hprev;

  # Apply all overlays: unbreak -> snapshot -> fixups
  snapshotPackageSet = baseHaskellPackages.override {
    overrides = lib.composeManyExtensions [
      unbreakAllOverlay
      snapshotOverlay
      fixupOverlay
    ];
  };

in
snapshotPackageSet
