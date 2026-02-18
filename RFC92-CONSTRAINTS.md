# RFC 92 Constraints

Read this file at the start of every session working on RFC 92 support.

## Hard Constraints

1. **NO IFD** - Never use `builtins.readFile` on a derivation output
2. **NO nixpkgs in planner** - Cannot `import <nixpkgs>` inside recursive-nix sandbox
3. **Pass deps as store paths** - All tools (GHC, coreutils, curl) must be resolved at eval time and passed to generated code via `builtins.storePath`
4. **Data flows forward only** - eval -> planner -> dynamic drv -> output

## Why "no nixpkgs in planner"?

When the planner runs `nix-instantiate` inside the recursive-nix sandbox:
- Evaluating nixpkgs creates derivations for stdenv, gcc, etc.
- These paths already exist in the Nix store (mounted read-only)
- `nix-instantiate` fails: "store path already exists in the sandbox"

## What This Means

You CANNOT use (inside planner-generated Nix code):
- `haskellPackages.mkDerivation`
- `callCabal2nix`
- `pkgs.runCommand`
- Any nixpkgs function

You MUST use:
- `builtins.derivation` directly
- Manual `runghc Setup.hs` invocation
- Pre-resolved store paths for ALL dependencies

## Pattern for Generated Code

```nix
# In planner output (generated at build time)
let
  # Store paths passed from eval time - these are dependencies
  ghc = builtins.storePath "/nix/store/...-ghc-9.6.4";
  coreutils = builtins.storePath "/nix/store/...-coreutils";
  bash = builtins.storePath "/nix/store/...-bash";
in
builtins.derivation {
  name = "my-package";
  system = "x86_64-linux";
  builder = "${bash}/bin/bash";
  # ... use ghc, coreutils directly ...
}
```

## Session Checklist

- [ ] Read this file
- [ ] Run `just test-rfc92-full` to see current state
- [ ] Read the relevant phase plan in `plans/rfc92/`
- [ ] Before writing code, verify it doesn't violate constraints above
