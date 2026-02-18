# Phase 4: User-Facing API

**Status**: NOT STARTED

## Goal

Create a clean `buildStackProjectFromLock` function that users can call:

```nix
{ pkgs ? import <nixpkgs> {} }:
let
  stix = import (fetchTarball "https://github.com/.../stix") { inherit pkgs; };
in
stix.buildStackProjectFromLock {
  src = ./.;
  # Optional: stackYaml = ./stack.yaml;
  # Optional: lockFile = ./stack.yaml.lock;
}
```

## Prerequisites

- Phase 3 complete (snapshot packages working)
- Or: decision to ship IFD version first, RFC 92 as opt-in

## API Design

```nix
buildStackProjectFromLock = {
  src,                    # Project source directory
  stackYaml ? null,       # Path to stack.yaml (default: src/stack.yaml)
  lockFile ? null,        # Path to lock file (default: src/stack.yaml.lock)
  useRFC92 ? false,       # Use RFC 92 (requires experimental features)
  # ... other options
}: derivation
```

## User Experience Goals

1. Works out of the box for simple projects
2. Clear error messages when something is missing
3. Documents required Nix configuration for RFC 92
4. Falls back gracefully if experimental features unavailable

## Integration Points

- Flake support: `packages.default = buildStackProjectFromLock { src = ./.; }`
- NixOS module: `services.myapp.package = buildStackProjectFromLock { ... }`
- CI: works on Hydra (main goal of RFC 92)

## Documentation Needed

- README with quick start
- Comparison with buildStackProject (current nixpkgs)
- Troubleshooting guide
- Examples for common scenarios

## Files to Create

- `default.nix` - main entry point
- `flake.nix` - flake interface
- `README.md` - user documentation
- `examples/` - example projects
