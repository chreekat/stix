{-# LANGUAGE OverloadedRecordDot #-}
{-# LANGUAGE OverloadedStrings #-}

{- | Parse Pantry tree binary blobs.

@
-}
module StackLock.PantryTree (
    TreeEntry (..),
    FileType (..),
    parseTree,
    renderTree,
    entriesToJson,
    base16Encode,
) where

import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.Char (ord)
import Data.List (sortOn)
import Data.Word (Word, Word8)

-- | File type in a pantry tree entry.
data FileType = FTNormal | FTExecutable
    deriving (Eq, Show)

-- | A single entry in a pantry tree.
data TreeEntry = TreeEntry
    { path :: !String
    , sha256 :: !ByteString
    -- ^ Raw 32 bytes
    , size :: !Word
    , type_ :: !FileType
    }
    deriving (Eq, Show)

{- | Parse a pantry tree blob. Returns 'Left' with an error message on failure.

Pantry tree format (from commercialhaskell\/pantry Pantry.Types):

@
Header: "map:" (4 bytes)
Per entry (sorted by filepath):
  Netstring filename:  {decimal_length}:{utf8_bytes}
  SHA256 hash:         32 raw bytes
  Netword file size:   {decimal_size}:
  File type:           \'N\' (normal) or \'X\' (executable)
No separators between entries.
-}
parseTree :: ByteString -> Either String [TreeEntry]
parseTree bs = do
    rest <- stripPrefix "map:" bs
    parseEntries rest []
    where
        stripPrefix tag input
            | BS.take (BS.length tag) input == tag = Right (BS.drop (BS.length tag) input)
            | otherwise = Left $ "Invalid header: expected 'map:', got " ++ show (BS.take 4 input)

        parseEntries input acc
            | BS.null input = Right (reverse acc)
            | otherwise = do
                (entry, rest) <- parseEntry input
                parseEntries rest (entry : acc)

        parseEntry input = do
            -- Filename (netstring)
            (nameLen, r1) <- parseNetword input
            when (BS.length r1 < fromIntegral nameLen) $
                Left "Unexpected EOF reading filename"
            let (nameBytes, r2) = BS.splitAt (fromIntegral nameLen) r1
                name = map (toEnum . fromIntegral) (BS.unpack nameBytes)
            -- SHA256 (32 raw bytes)
            when (BS.length r2 < 32) $
                Left "Unexpected EOF reading SHA256"
            let (sha, r3) = BS.splitAt 32 r2
            -- File size (netword)
            (fileSize, r4) <- parseNetword r3
            -- File type (1 byte)
            when (BS.null r4) $
                Left "Unexpected EOF reading file type"
            ft <- case BS.head r4 of
                0x4E -> Right FTNormal -- 'N'
                0x58 -> Right FTExecutable -- 'X'
                b -> Left $ "Unknown file type byte: " ++ show b
            let r5 = BS.drop 1 r4
            Right (TreeEntry {path = name, sha256 = sha, size = fileSize, type_ = ft}, r5)

        when :: Bool -> Either String () -> Either String ()
        when True e = e
        when False _ = Right ()

-- | Parse a netword: decimal ASCII digits followed by ':'.
parseNetword :: ByteString -> Either String (Word, ByteString)
parseNetword bs =
    case BS.elemIndex (fromIntegral (ord ':')) bs of
        Nothing -> Left "Expected ':' in netword"
        Just colonIdx ->
            let digits = BS.take colonIdx bs
                rest = BS.drop (colonIdx + 1) bs
             in case parseDecimal digits of
                    Nothing -> Left $ "Invalid decimal in netword: " ++ show digits
                    Just n -> Right (n, rest)

-- | Parse a decimal number from ASCII digits in a ByteString.
parseDecimal :: ByteString -> Maybe Word
parseDecimal bs
    | BS.null bs = Nothing
    | otherwise = go 0 (BS.unpack bs)
    where
        go :: Word -> [Word8] -> Maybe Word
        go acc [] = Just acc
        go acc (b : rest)
            | b >= 0x30 && b <= 0x39
            , acc * 10 >= acc -- Avoid overflow
                =
                go (acc * 10 + fromIntegral (b - 0x30)) rest
            | otherwise = Nothing

{- | Re-serialize a list of tree entries into the pantry binary format.
Entries are sorted by path before serialization (canonical form).
-}
renderTree :: [TreeEntry] -> ByteString
renderTree entries =
    BS.concat $ "map:" : map renderEntry (sortOn (.path) entries)
    where
        renderEntry entry =
            let pathBytes = BS.pack (map (fromIntegral . fromEnum) entry.path)
                lenStr = BS.pack (map (fromIntegral . fromEnum) (show (BS.length pathBytes)))
                sizeStr = BS.pack (map (fromIntegral . fromEnum) (show entry.size))
                ftByte = case entry.type_ of
                    FTNormal -> BS.singleton 0x4E
                    FTExecutable -> BS.singleton 0x58
             in BS.concat [lenStr, ":", pathBytes, entry.sha256, sizeStr, ":", ftByte]

{- | Render entries as a JSON array string. Minimal JSON output without
pulling in an aeson dependency.
-}
entriesToJson :: [TreeEntry] -> String
entriesToJson entries =
    "[" ++ go entries ++ "\n]\n"
    where
        go [] = ""
        go [e] = "\n  " ++ entryJson e
        go (e : es) = "\n  " ++ entryJson e ++ "," ++ go es

        entryJson entry =
            "{\"path\":"
                ++ jsonString entry.path
                ++ ",\"sha256\":\""
                ++ base16Encode entry.sha256
                ++ "\",\"size\":"
                ++ show entry.size
                ++ ",\"type\":\""
                ++ ftStr entry.type_
                ++ "\"}"

        ftStr FTNormal = "normal"
        ftStr FTExecutable = "executable"

        jsonString s = "\"" ++ concatMap escapeChar s ++ "\""

        escapeChar '"' = "\\\""
        escapeChar '\\' = "\\\\"
        escapeChar c
            | fromEnum c < 0x20 = "\\u" ++ pad4 (showHex' (fromEnum c))
            | otherwise = [c]

        pad4 s = replicate (4 - length s) '0' ++ s
        showHex' 0 = "0"
        showHex' n = reverse (go' n)
            where
                go' 0 = ""
                go' x = hexDigit (x `mod` 16) : go' (x `div` 16)
        hexDigit d
            | d < 10 = toEnum (fromEnum '0' + d)
            | otherwise = toEnum (fromEnum 'a' + d - 10)

-- | Encode a raw 'ByteString' as a lowercase hex (base-16) string.
base16Encode :: ByteString -> String
base16Encode = concatMap (\b -> [hexDigit (fromIntegral b `div` 16), hexDigit (fromIntegral b `mod` 16)]) . BS.unpack
    where
        hexDigit :: Int -> Char
        hexDigit d
            | d < 10 = toEnum (fromEnum '0' + d)
            | otherwise = toEnum (fromEnum 'a' + d - 10)
