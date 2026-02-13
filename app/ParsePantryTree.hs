{- | CLI tool: reads a pantry tree blob from stdin, outputs JSON to stdout.

Usage:
  cat tree_blob | parse-pantry-tree
  curl -s https://casa.stackage.org/<sha256> | parse-pantry-tree
-}
module Main where

import Data.ByteString qualified as BS
import StackLock.PantryTree (entriesToJson, parseTree)
import System.Exit (exitFailure)
import System.IO (hPutStrLn, stderr)

main :: IO ()
main = do
    input <- BS.getContents
    if BS.null input
        then do
            hPutStrLn stderr "Error: no input data"
            exitFailure
        else case parseTree input of
            Left err -> do
                hPutStrLn stderr $ "Error parsing tree: " ++ err
                exitFailure
            Right entries ->
                putStr (entriesToJson entries)
