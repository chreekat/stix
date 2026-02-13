{-# LANGUAGE OverloadedRecordDot #-}
{-# LANGUAGE OverloadedStrings #-}

{- | Test suite for StackLock.PantryTree

All tests use local fixture files — no network access required.

Fixtures in tests\/fixtures\/. Examples:
  configurator-pg-0.2.11.tree  — real tree blob from Casa (36 files)
  fuzzyset-0.2.4.tree          — real tree blob from Casa (10 files)
  synthetic.tree               — hand-crafted blob with 2 files (normal + executable)
  setup-hs.blob                — a single file blob (Setup.hs, 46 bytes)
-}
module Main where

import Data.ByteString qualified as BS
import Data.List (sort)
import StackLock.PantryTree (FileType (..), TreeEntry (..), base16Encode, entriesToJson, parseTree, renderTree)
import System.FilePath ((</>))
import Test.Tasty
import Test.Tasty.HUnit

fixturesDir :: FilePath
fixturesDir = "tests" </> "fixtures"

-- | Load and parse a fixture, failing the test on parse error.
loadTree :: FilePath -> IO [TreeEntry]
loadTree name = do
    bs <- BS.readFile (fixturesDir </> name)
    case parseTree bs of
        Left err -> assertFailure ("Parse failed: " ++ err) >> pure []
        Right entries -> pure entries

main :: IO ()
main =
    defaultMain $
        testGroup
            "StackLock.PantryTree"
            [ syntheticTests
            , configuratorPgTests
            , fuzzysetTests
            , errorTests
            , roundtripTests
            , jsonTests
            ]

-- ---------------------------------------------------------------
-- Synthetic tree (hand-crafted, 2 files)
-- ---------------------------------------------------------------

syntheticTests :: TestTree
syntheticTests =
    testGroup
        "Synthetic tree"
        [ testCase "entry count" $ do
            es <- loadTree "synthetic.tree"
            length es @?= 2
        , testCase "filenames sorted" $ do
            es <- loadTree "synthetic.tree"
            map (.path) es @?= ["hello.txt", "run.sh"]
        , testCase "hello.txt fields" $ do
            es <- loadTree "synthetic.tree"
            let [e, _] = es
            e.path @?= "hello.txt"
            -- SHA256 of "Hello\n"
            base16Encode e.sha256 @?= "66a045b452102c59d840ec097d59d9467e13a3f34f6494e539ffd32c1bb35f18"
            e.size @?= 6
            e.type_ @?= FTNormal
        , testCase "run.sh executable" $ do
            es <- loadTree "synthetic.tree"
            let [_, e] = es
            e.path @?= "run.sh"
            -- SHA256 of "#!/bin/sh\necho hi\n"
            base16Encode e.sha256 @?= "299001868fb8c02fd431c336c6d058f5558c5dff5b5af5e6fe04b870a6a9cbba"
            e.size @?= 18
            e.type_ @?= FTExecutable
        ]

-- ---------------------------------------------------------------
-- configurator-pg-0.2.11 (real, 36 files)
-- ---------------------------------------------------------------

configuratorPgTests :: TestTree
configuratorPgTests =
    testGroup
        "configurator-pg-0.2.11"
        [ testCase "entry count" $ do
            es <- loadTree "configurator-pg-0.2.11.tree"
            length es @?= 36
        , testCase "paths sorted" $ do
            es <- loadTree "configurator-pg-0.2.11.tree"
            let paths = map (.path) es
            paths @?= sort paths
        , testCase "cabal file present" $ do
            es <- loadTree "configurator-pg-0.2.11.tree"
            let [cabal] = filter (\e -> ".cabal" `isSuffix` e.path) es
            cabal.path @?= "configurator-pg.cabal"
            cabal.size @?= 2850
        , testCase "all entries normal" $ do
            es <- loadTree "configurator-pg-0.2.11.tree"
            mapM_ (\e -> e.type_ @?= FTNormal) es
        , testCase "all entries have valid sha256 (32 bytes)" $ do
            es <- loadTree "configurator-pg-0.2.11.tree"
            mapM_ (\e -> BS.length e.sha256 @?= 32) es
        , testCase "all entries have positive size" $ do
            es <- loadTree "configurator-pg-0.2.11.tree"
            mapM_ (\e -> assertBool ("size > 0 for " ++ e.path) (e.size > 0)) es
        , testCase "Setup.hs hash matches blob fixture" $ do
            es <- loadTree "configurator-pg-0.2.11.tree"
            blobContent <- BS.readFile (fixturesDir </> "setup-hs.blob")
            let [setupEntry] = filter (\e -> e.path == "Setup.hs") es
            base16Encode setupEntry.sha256
                @?= "5066653559d4d6134b022d66a634a17fdcf8db35d28b447e581fec284afa4689"
            setupEntry.size @?= fromIntegral (BS.length blobContent)
        , testCase "subdirectory paths present" $ do
            es <- loadTree "configurator-pg-0.2.11.tree"
            let deepPaths = filter ('/' `elem`) (map (.path) es)
            assertBool "has files in subdirectories" (not (null deepPaths))
            assertBool "has src/Data/Configurator.hs" $
                "src/Data/Configurator.hs" `elem` map (.path) es
        ]

-- ---------------------------------------------------------------
-- fuzzyset-0.2.4 (real, 10 files)
-- ---------------------------------------------------------------

fuzzysetTests :: TestTree
fuzzysetTests =
    testGroup
        "fuzzyset-0.2.4"
        [ testCase "entry count" $ do
            es <- loadTree "fuzzyset-0.2.4.tree"
            length es @?= 10
        , testCase "cabal file present" $ do
            es <- loadTree "fuzzyset-0.2.4.tree"
            let [cabal] = filter (\e -> ".cabal" `isSuffix` e.path) es
            cabal.path @?= "fuzzyset.cabal"
        , testCase "shared Setup.hs hash" $ do
            es <- loadTree "fuzzyset-0.2.4.tree"
            let [setupEntry] = filter (\e -> e.path == "Setup.hs") es
            -- Same Setup.hs as configurator-pg (CAS deduplication)
            base16Encode setupEntry.sha256
                @?= "5066653559d4d6134b022d66a634a17fdcf8db35d28b447e581fec284afa4689"
        ]

-- ---------------------------------------------------------------
-- Error handling
-- ---------------------------------------------------------------

errorTests :: TestTree
errorTests =
    testGroup
        "Error handling"
        [ testCase "empty input" $ do
            case parseTree BS.empty of
                Left _ -> pure ()
                Right _ -> assertFailure "Expected parse failure on empty input"
        , testCase "bad header" $ do
            case parseTree "bad:header" of
                Left _ -> pure ()
                Right _ -> assertFailure "Expected parse failure on bad header"
        , testCase "truncated blob" $ do
            bs <- BS.readFile (fixturesDir </> "synthetic.tree")
            case parseTree (BS.take 20 bs) of
                Left _ -> pure ()
                Right _ -> assertFailure "Expected parse failure on truncated blob"
        , testCase "empty tree (header only)" $ do
            case parseTree "map:" of
                Left err -> assertFailure ("Unexpected failure: " ++ err)
                Right entries -> entries @?= []
        ]

-- ---------------------------------------------------------------
-- Roundtrip: parse then render should produce original bytes
-- ---------------------------------------------------------------

roundtripTests :: TestTree
roundtripTests =
    testGroup
        "Roundtrip (parse >> render == identity)"
        [ testCase "synthetic" $ roundtrip "synthetic.tree"
        , testCase "configurator-pg" $ roundtrip "configurator-pg-0.2.11.tree"
        , testCase "fuzzyset" $ roundtrip "fuzzyset-0.2.4.tree"
        ]

roundtrip :: FilePath -> IO ()
roundtrip fixture = do
    bs <- BS.readFile (fixturesDir </> fixture)
    case parseTree bs of
        Left err -> assertFailure ("Parse failed: " ++ err)
        Right entries -> renderTree entries @?= bs

-- ---------------------------------------------------------------
-- JSON output (entriesToJson escaping)
-- ---------------------------------------------------------------

-- | Helper: make a dummy entry with the given path, for testing JSON escaping.
dummyEntry :: String -> TreeEntry
dummyEntry p =
    TreeEntry
        { path = p
        , sha256 = BS.replicate 32 0
        , size = 0
        , type_ = FTNormal
        }

jsonTests :: TestTree
jsonTests =
    testGroup
        "JSON escaping"
        [ testCase "double quote in path" $ do
            let json = entriesToJson [dummyEntry "say\"hello"]
            assertBool "escaped double quote" ("say\\\"hello" `isIn` json)
        , testCase "backslash in path" $ do
            let json = entriesToJson [dummyEntry "a\\b"]
            assertBool "escaped backslash" ("a\\\\b" `isIn` json)
        , testCase "control character (newline) in path" $ do
            let json = entriesToJson [dummyEntry "a\nb"]
            assertBool "escaped newline as \\u000a" ("a\\u000ab" `isIn` json)
        , testCase "empty entries" $ do
            entriesToJson [] @?= "[\n]\n"
        , testCase "normal path unescaped" $ do
            let json = entriesToJson [dummyEntry "src/Foo.hs"]
            assertBool "path present verbatim" ("src/Foo.hs" `isIn` json)
        ]

isIn :: String -> String -> Bool
isIn needle haystack = any (needle `isPrefixOf'`) (tails' haystack)
    where
        isPrefixOf' [] _ = True
        isPrefixOf' _ [] = False
        isPrefixOf' (a : as) (b : bs) = a == b && isPrefixOf' as bs
        tails' [] = [[]]
        tails' xs@(_ : xs') = xs : tails' xs'

-- ---------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------

isSuffix :: String -> String -> Bool
isSuffix suffix str = drop (length str - length suffix) str == suffix
