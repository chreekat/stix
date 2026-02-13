# build-stack-project-from-lock.nix
#    :: { callPackage, fetchurl }
#    -> { src :: Path
#       , lockFile :: Path
#       , name :: String
#       }
#    -> Derivation
#
# Build a Haskell stack project from its lock file.
#
# This uses the snapshot as the source of truth for package versions.
# All packages are built from Casa-reconstructed sources.
#
# IFD USAGE (to be eliminated with RFC 92):
# - mkSnapshotPackageSet uses IFD (snapshot parsing, source reconstruction)
# - callCabal2nix for building packages
#
# Usage:
#   buildStackProjectFromLock {
#     src = ./my-stack-project;
#     lockFile = ./my-stack-project/stack-lock.json;
#     name = "my-project";
#   }
#
{ callPackage, fetchurl }:

{
  src,
  lockFile,
  name,
}:

let
  # Parse the lock file
  parseLock = import ./parse-lock.nix;
  lockData = parseLock { inherit lockFile; };

  # Fetch the snapshot YAML
  snapshotYaml = fetchurl {
    url = lockData.snapshot.url;
    sha256 = lockData.snapshot.sha256;
  };

  # Create the snapshot package set with extra-deps
  mkSnapshotPackageSet = callPackage ./mk-snapshot-package-set.nix { };

  snapshotPackageSet = mkSnapshotPackageSet {
    inherit snapshotYaml;
    extraDeps = lockData.packages;
  };

  # Build the main project using the snapshot package set
  mainPackage = snapshotPackageSet.callCabal2nix name src { };

in
mainPackage
