# proof-of-concept.nix
#
# Minimal proof of concept for RFC 92 dynamic derivations.
# This demonstrates the core mechanism before applying it to stack builds.
#
# Based on obsidiansystems/sandstone pattern.
#
# Requires these experimental features in your NixOS config:
#   nix.settings.experimental-features = [
#     "nix-command" "flakes" "ca-derivations" "dynamic-derivations" "recursive-nix"
#   ];
#
# Usage:
#   nix-build nix/rfc92/proof-of-concept.nix -A default
#
{ pkgs ? import <nixpkgs> { } }:

let
  # The planner derivation produces a .drv file as output.
  # It uses recursive-nix to call nix-instantiate inside the builder.
  #
  # Pattern from obsidiansystems/sandstone:
  # - __contentAddressed = true with outputHashMode = "text"
  # - requiredSystemFeatures = [ "recursive-nix" ]
  # - Build command produces the .drv file contents to $out
  planner = pkgs.stdenv.mkDerivation {
    name = "hello-dynamic.drv";

    # Content-addressed output - required for dynamic derivations
    __contentAddressed = true;
    outputHashMode = "text";
    outputHashAlgo = "sha256";

    nativeBuildInputs = [ pkgs.nix ];

    # Required for recursive-nix
    requiredSystemFeatures = [ "recursive-nix" ];

    # Pass the nixpkgs path so we can reference it in the generated expression
    nixpkgsPath = pkgs.path;

    # The Nix expression to generate - passed as a file to avoid quoting issues
    # NOTE: The derivation name here MUST match the planner derivation name (without .drv)
    generatedNix = pkgs.writeText "generated.nix" ''
      builtins.derivation {
        name = "hello-dynamic";
        system = "${builtins.currentSystem}";
        builder = "/bin/sh";
        args = [ "-c" "echo 'Hello from a dynamically generated derivation!' > $out" ];
      }
    '';

    buildCommand = ''
      # Enable experimental features for nix-instantiate
      export NIX_CONFIG='extra-experimental-features = nix-command ca-derivations dynamic-derivations'

      # Instantiate the Nix expression to get the .drv path
      drvPath=$(nix-instantiate $generatedNix)

      # Copy the .drv file contents to output
      cat "$drvPath" > $out
    '';
  };

  # Reference the output of the dynamically-produced derivation
  # builtins.outputOf takes a derivation output path and an output name
  dynamicOutput = builtins.outputOf planner.outPath "out";

  # To actually build the dynamic derivation, we need to reference its output
  # in another derivation. This wrapper just copies the result.
  wrapper = pkgs.runCommand "dynamic-wrapper" { } ''
    cat ${dynamicOutput} > $out
  '';

in
{
  inherit planner wrapper;

  # This is what you'd actually build - it triggers the full chain:
  # 1. Build planner -> produces .drv file
  # 2. Nix reads the .drv and builds it -> produces hello-from-dynamic
  # 3. Build wrapper -> copies the result
  default = wrapper;
}
