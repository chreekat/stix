# fetchUrl :: { fetchurl :: Fetcher } -> { sha256 :: String } -> Derivation
#
# Fetch a blob from Casa (Content-Addressable Storage Archive) by its SHA256 hash.
#
# Casa stores every Hackage package's individual files and pantry tree manifests,
# each keyed by SHA256. This function wraps fetchurl to produce a fixed-output
# derivation that is sandboxed, cached, and content-verified.
#
# Usage:
#   fetchCasaBlob { sha256 = "7b4daa4ea970335414f26b313a168cd12182b7b34ea8af2616c83d38699c4301"; }
#
{ fetchurl }:

{ sha256 }:

fetchurl {
  url = "https://casa.stackage.org/${sha256}";
  sha256 = sha256;
  name = "casa-blob-${sha256}";
}
