# stix justfile
# Run `just` to see available recipes

# Default: run all tests
default: test

# Run all tests (Haskell + Nix)
test: test-hs test-nix

# Run Haskell tests
test-hs:
    cabal test all

# Run Nix tests (offline, fast)
test-nix:
    @echo "Running parse-lock-test.nix..."
    @nix-instantiate --eval nix/tests/parse-lock-test.nix --strict
    @echo "Running parse-lock-edge-cases-test.nix..."
    @nix-instantiate --eval nix/tests/parse-lock-edge-cases-test.nix --strict
    @echo "All Nix tests passed!"

# Run Nix integration tests (requires network, slower)
test-nix-network:
    @echo "Running reconstruct-package-test.nix (fetches from Casa)..."
    nix-build nix/tests/reconstruct-package-test.nix
    @echo "Running build-stack-project-test.nix (builds with extra-deps from Casa)..."
    nix-build nix/tests/build-stack-project-test.nix
    @echo "Network tests passed!"

# Run all tests including network tests
test-all: test test-nix-network

# Build all Haskell components
build:
    cabal build all

# Run the parse-pantry-tree CLI on a file
parse-tree file:
    cabal run parse-pantry-tree < {{file}}

# Fetch a tree blob from Casa and parse it
fetch-tree sha256:
    curl -s "https://casa.stackage.org/{{sha256}}" | cabal run parse-pantry-tree

# Clean build artifacts
clean:
    cabal clean
    rm -rf dist-newstyle

# Format all code (Haskell + Nix)
fmt: fmt-hs fmt-nix

# Format Haskell code
fmt-hs:
    fourmolu --mode inplace src app tests

# Format Nix code
fmt-nix:
    find nix -name '*.nix' -exec nixfmt {} \;

# Check all formatting
fmt-check: fmt-check-hs fmt-check-nix

# Check Haskell code formatting
fmt-check-hs:
    fourmolu --mode check src app tests

# Check Nix code formatting
fmt-check-nix:
    find nix -name '*.nix' -exec nixfmt --check {} \;

# Start a cabal repl with the library
repl:
    cabal repl stix

# Start a nix repl with the parser loaded
repl-nix:
    nix repl --expr 'let parseLock = import ./nix/parse-lock.nix; in { inherit parseLock; }'

# Test RFC 92 dynamic derivations proof of concept
test-rfc92-poc:
    nix-build nix/rfc92/proof-of-concept.nix -A default

# Test RFC 92 single package validation - source assembly (requires ca-derivations, dynamic-derivations, recursive-nix)
test-rfc92-validate:
    nix-build nix/rfc92/validate-single-package.nix -A result

# Test RFC 92 compile validation - full GHC build (requires ca-derivations, dynamic-derivations, recursive-nix)
test-rfc92-compile:
    nix-build nix/rfc92/validate-compile.nix -A result

# Test RFC 92 full project build - extra-deps + local packages (requires ca-derivations, dynamic-derivations, recursive-nix)
test-rfc92-full:
    nix-build nix/rfc92/build-full-project.nix -A result

# Test RFC 92 minimal project (no extra-deps)
test-rfc92-minimal:
    nix-build nix/rfc92/test-minimal.nix -A result

# Run all RFC 92 tests
test-rfc92-all: test-rfc92-minimal test-rfc92-full

# Test RFC 92 stack builder (requires ca-derivations, dynamic-derivations, recursive-nix)
test-rfc92:
    nix-build nix/rfc92/build-stack-project.nix -A default
