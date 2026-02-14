# fetchCasaBlob :: { sha256 :: String } -> StorePath
#
# Fetch a blob from Casa (Content-Addressable Storage Archive) by its SHA256 hash.
#
# Casa stores every Hackage package's individual files and pantry tree manifests,
# each keyed by SHA256. This uses builtins.fetchurl to ensure the derivation is
# completely independent of nixpkgs, producing consistent store paths.
#
# Usage:
#   fetchCasaBlob { sha256 = "7b4daa4ea970335414f26b313a168cd12182b7b34ea8af2616c83d38699c4301"; }
#
{ sha256 }:

builtins.fetchurl {
  url = "https://casa.stackage.org/${sha256}";
  sha256 = sha256;
  name = "casa-blob-${sha256}";
}
