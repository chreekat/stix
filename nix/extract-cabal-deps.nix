# extract-cabal-deps.nix
#    :: { lib, runCommand, cabal2nix }
#    -> { src :: Path, name :: String }
#    -> { pname :: String
#       , version :: String
#       , libraryHaskellDepends :: [String]
#       , executableHaskellDepends :: [String]
#       , testHaskellDepends :: [String]
#       , benchmarkHaskellDepends :: [String]
#       , setupHaskellDepends :: [String]
#       , librarySystemDepends :: [String]
#       , libraryPkgconfigDepends :: [String]
#       , executableSystemDepends :: [String]
#       , executablePkgconfigDepends :: [String]
#       , libraryToolDepends :: [String]
#       , executableToolDepends :: [String]
#       }
#
# Extract dependency information from a Haskell package source.
#
# This runs cabal2nix to generate a .nix file, then imports it with mock
# dependencies to capture the dependency names without resolving them.
#
# HACK: We use a mock mkDerivation that just returns its arguments, and
# mock package arguments that are just their own names as strings. This
# lets us "call" the generated function and capture the dependency lists
# as strings rather than actual derivations.
#
# This approach is fragile and relies on cabal2nix's output format being
# stable. A cleaner solution would be a dedicated cabal-to-json tool that
# parses .cabal files directly. The Cabal library can do this, but would
# require a Haskell tool (adding build complexity). For now, this hack
# works and avoids adding more Haskell tooling to the build.
#
# IFD USAGE:
# - Runs cabal2nix (derivation)
# - Imports the generated .nix file at eval time
#
# The key insight is that this IFD happens OUTSIDE the haskellPackages
# overlay, so it doesn't cause recursion when the overlay is evaluated.
#
{
  lib,
  runCommand,
  cabal2nix,
  glibcLocales,
}:

{ src, name }:

let
  # Run cabal2nix to generate a .nix file
  generatedNix =
    runCommand "${name}-cabal2nix.nix"
      {
        nativeBuildInputs = [ cabal2nix ];
        preferLocalBuild = true;
        allowSubstitutes = false;
        # Set locale for Unicode support in cabal files
        LANG = "en_US.UTF-8";
        LC_ALL = "en_US.UTF-8";
        LOCALE_ARCHIVE = "${glibcLocales}/lib/locale/locale-archive";
      }
      ''
        cabal2nix ${src} > $out
      '';

  # Import the generated Nix file
  # The generated file is a function: { mkDerivation, base, text, ... }: mkDerivation { ... }
  # We call it with a mock mkDerivation that captures the arguments
  generatedFn = import generatedNix;

  # Get the expected arguments from the function
  fnArgs = lib.functionArgs generatedFn;
  argNames = builtins.attrNames fnArgs;

  # Create a mock mkDerivation that captures the derivation attrs
  mockMkDerivation = attrs: attrs;

  # Create mock arguments for all expected function arguments
  # Each mock is just a string of the argument name
  mockArgs =
    let
      specialArgs = {
        mkDerivation = mockMkDerivation;
        lib = {
          licenses = {
            bsd3 = "bsd3";
            mit = "mit";
          };
        };
      };
    in
    lib.genAttrs argNames (
      argName: if specialArgs ? ${argName} then specialArgs.${argName} else argName
    );

  # Call the generated function with mock args
  capturedAttrs = generatedFn mockArgs;

  # Extract dependency names from the captured attrs
  extractDeps =
    attr:
    let
      val = capturedAttrs.${attr} or [ ];
    in
    if builtins.isList val then
      map (
        dep:
        if builtins.isString dep then
          dep
        else
          builtins.trace "Non-string dep in ${attr}: ${builtins.typeOf dep}" (toString dep)
      ) val
    else
      [ ];

in
{
  pname = capturedAttrs.pname or name;
  version = capturedAttrs.version or "0";
  # Haskell dependencies
  libraryHaskellDepends = extractDeps "libraryHaskellDepends";
  executableHaskellDepends = extractDeps "executableHaskellDepends";
  testHaskellDepends = extractDeps "testHaskellDepends";
  benchmarkHaskellDepends = extractDeps "benchmarkHaskellDepends";
  setupHaskellDepends = extractDeps "setupHaskellDepends";
  # System/native dependencies
  librarySystemDepends = extractDeps "librarySystemDepends";
  libraryPkgconfigDepends = extractDeps "libraryPkgconfigDepends";
  executableSystemDepends = extractDeps "executableSystemDepends";
  executablePkgconfigDepends = extractDeps "executablePkgconfigDepends";
  # Build tool dependencies (happy, alex, c2hs, etc.)
  libraryToolDepends = extractDeps "libraryToolDepends";
  executableToolDepends = extractDeps "executableToolDepends";
  inherit src;
}
