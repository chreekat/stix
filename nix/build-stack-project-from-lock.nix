# build-stack-project-from-lock.nix
#    :: { callPackage, fetchurl, runCommand, yq-go, lib }
#    -> { src :: Path
#       , lockFile :: Path
#       , stackYaml :: Path?
#       }
#    -> AttrSet Derivation
#
# Build a Haskell stack project from its lock file.
#
# This uses the snapshot as the source of truth for package versions.
# All packages are built from Casa-reconstructed sources.
#
# For multi-package projects, returns an attrset of all local packages.
# Package names are derived from the .cabal file in each package directory.
#
# IFD USAGE (to be eliminated with RFC 92):
# - mkSnapshotPackageSet uses IFD (snapshot parsing, source reconstruction)
# - callCabal2nix for building packages
# - yq to parse stack.yaml for package list
#
# Usage:
#   buildStackProjectFromLock {
#     src = ./my-stack-project;
#     lockFile = ./my-stack-project/stack.yaml.lock;
#   }
#   # Returns: { pkg1 = <drv>; pkg2 = <drv>; }
#
{
  callPackage,
  fetchurl,
  runCommand,
  yq-go,
  lib,
}:

{
  src,
  lockFile ? src + "/stack.yaml.lock",
  stackYaml ? src + "/stack.yaml",
}:

let
  # Parse the lock file (YAML)
  parseLock = callPackage ./parse-lock.nix { };
  lockData = parseLock { inherit lockFile; };

  # Parse stack.yaml to get local packages list and allow-newer config
  stackConfigJson =
    runCommand "stack-config.json"
      {
        nativeBuildInputs = [ yq-go ];
      }
      ''
        yq -o=json '{"packages": (.packages // ["."]), "allowNewer": (.["allow-newer"] // false), "allowNewerDeps": (.["allow-newer-deps"] // [])}' < ${stackYaml} > $out
      '';

  stackConfig = builtins.fromJSON (builtins.readFile stackConfigJson);
  packagePaths = stackConfig.packages;

  # allow-newer config for jailbreaking packages
  allowNewerConfig = {
    allowNewer = stackConfig.allowNewer;
    allowNewerDeps = stackConfig.allowNewerDeps;
  };

  # Normalize paths (remove leading ./)
  normalizePath =
    p:
    let
      stripped = lib.removePrefix "./" p;
    in
    if stripped == "." then "" else stripped;

  # Fetch the snapshot YAML
  snapshotYaml = fetchurl {
    url = lockData.snapshot.url;
    sha256 = lockData.snapshot.sha256;
  };

  # Create the snapshot package set with extra-deps
  mkSnapshotPackageSet = callPackage ./mk-snapshot-package-set.nix { };

  snapshotPackageSet = mkSnapshotPackageSet {
    inherit snapshotYaml allowNewerConfig;
    extraDeps = lockData.packages;
  };

  # Extract package name from source using cabal2nix
  # This handles both .cabal files and hpack (package.yaml)
  extractPackageName = callPackage ./extract-cabal-deps.nix { };

  # Extract package info (name, src) for each local package
  getPackageInfo =
    pkgPath:
    let
      normalizedPath = normalizePath pkgPath;
      pkgSrc = if normalizedPath == "" then src else src + "/${normalizedPath}";

      # Use cabal2nix to get package name (handles both .cabal and hpack)
      # The "name" parameter here is just for the intermediate derivation name
      depInfo = extractPackageName { src = pkgSrc; name = "local-pkg-${normalizedPath}"; };
    in
    {
      name = depInfo.pname;
      src = pkgSrc;
    };

  localPackageInfos = map getPackageInfo packagePaths;

  # Create overlay that adds all local packages to the package set.
  # This allows local packages to depend on each other via hfinal.
  localOverlay =
    hfinal: hprev:
    lib.listToAttrs (
      map (info: {
        inherit (info) name;
        value = hprev.callCabal2nix info.name info.src { };
      }) localPackageInfos
    );

  # Apply local overlay on top of snapshot package set.
  # Use .extend to ADD to the existing overlays, not replace them.
  # (.override { overrides = X } would throw away snapshotPackageSet's overlays!)
  finalPackageSet = snapshotPackageSet.extend localOverlay;

  # Extract just the local packages from the final set
  packages = map (info: {
    inherit (info) name;
    value = finalPackageSet.${info.name};
  }) localPackageInfos;

in
lib.listToAttrs packages
