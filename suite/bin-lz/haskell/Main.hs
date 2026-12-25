module Main (main) where

import Control.Monad (foldM, forM_, unless)
import Control.Monad.ST (ST)
import Control.Monad.State.Strict (State, evalState)
import Data.Bits (shiftL, shiftR, (.&.), (.|.))
import Data.ByteString qualified as B
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding (encodeUtf8)
import Data.Vector.Unboxed (Vector, (!))
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable (STVector)
import Data.Vector.Unboxed.Mutable qualified as M
import Data.Word (Word32, Word8)
import Lib
import Numeric (showHex)
import System.Exit (die)

type Bytes = Vector Word8

logSize, textSize, blockSize :: Int
logSize = 5_242_880
textSize = 4_194_304
blockSize = 262_144

tableBits, minMatch, maxOffset :: Int
tableBits = 14
minMatch = 4
maxOffset = 65_535

-- | The format wants the end of a block free of matches.
lastMatchStart, lastLiterals :: Int
lastMatchStart = 12
lastLiterals = 5

-- Compressing. What writes to the output takes the position to write at and returns the next one.

putByte :: STVector s Word8 -> Int -> Int -> ST s Int
putByte out at byte = (at + 1) <$ M.write out at (fromIntegral byte)

putLength :: STVector s Word8 -> Int -> Int -> ST s Int
putLength out at size
  | size >= 255 = putByte out at 255 >>= \next -> putLength out next (size - 255)
  | otherwise = putByte out at size

putLiterals :: STVector s Word8 -> Int -> Bytes -> Int -> ST s Int
putLiterals out at literals matchNibble = do
  afterToken <- putByte out at (min 15 count `shiftL` 4 .|. matchNibble)
  start <- if count >= 15 then putLength out afterToken (count - 15) else pure afterToken
  U.copy (M.slice start count out) literals
  pure (start + count)
  where
    count = U.length literals

putSequence :: STVector s Word8 -> Int -> Bytes -> Int -> Int -> ST s Int
putSequence out at literals offset matchSize = do
  afterLiterals <- putLiterals out at literals (min 15 extra)
  afterOffset <- putByte out afterLiterals offset >>= \next -> putByte out next (offset `shiftR` 8)
  if extra >= 15 then putLength out afterOffset (extra - 15) else pure afterOffset
  where
    extra = matchSize - minMatch

readWord :: Bytes -> Int -> Word32
readWord input at = byte 0 .|. byte 1 `shiftL` 8 .|. byte 2 `shiftL` 16 .|. byte 3 `shiftL` 24
  where
    byte n = fromIntegral (input ! (at + n))

compress :: Bytes -> Bytes
compress input = U.create $ do
  table <- M.replicate (1 `shiftL` tableBits) (-1)
  out <- M.new (size + size `quot` 255 + 16)
  let go literals pos at
        | pos + lastMatchStart > size = putLiterals out at (U.drop literals input) 0
        | otherwise = do
            let word = readWord input pos
                slot = fromIntegral ((word * 2_654_435_761) `shiftR` (32 - tableBits))
            candidate <- M.read table slot
            M.write table slot pos
            if candidate >= 0 && pos - candidate <= maxOffset && readWord input candidate == word
              then do
                let offset = pos - candidate
                    end = matchEnd offset (pos + minMatch)
                next <- putSequence out at (U.slice literals (pos - literals) input) offset (end - pos)
                go end end next
              else go literals (pos + 1) at
  packedSize <- go 0 0 0
  pure (M.take packedSize out)
  where
    size = U.length input
    matchEnd offset end
      | end + lastLiterals < size && input ! end == input ! (end - offset) = matchEnd offset (end + 1)
      | otherwise = end

-- Decompressing

-- | A length that starts with four bits of the token, and the position behind it.
readLength :: Bytes -> Int -> Int -> (Int, Int)
readLength packed at nibble
  | nibble < 15 = (nibble, at)
  | otherwise = go at nibble
  where
    go from size
      | byte < 255 = (size + byte, from + 1)
      | otherwise = go (from + 1) (size + byte)
      where
        byte = fromIntegral (packed ! from)

decompress :: Bytes -> Int -> Bytes
decompress packed originalSize = U.create $ do
  out <- M.new originalSize
  let go from at = do
        let token = byte from
            (literals, literalsFrom) = readLength packed (from + 1) (token `shiftR` 4)
            literalsEnd = literalsFrom + literals
            matchAt = at + literals
        U.copy (M.slice at literals out) (U.slice literalsFrom literals packed)
        unless (literalsEnd == U.length packed) $ do
          let offset = byte literalsEnd .|. byte (literalsEnd + 1) `shiftL` 8
              (extra, next) = readLength packed (literalsEnd + 2) (token .&. 15)
              end = matchAt + minMatch + extra
          forM_ [matchAt .. end - 1] $ \n -> M.read out (n - offset) >>= M.write out n
          go next end
  go 0 0
  pure out
  where
    byte n = fromIntegral (packed ! n) :: Int

-- The log

padded :: Int -> Int -> Text
padded width n = T.justifyRight width '0' (T.show n)

makeTime :: Int -> Text
makeTime ms =
  T.concat
    [ "2026-10-",
      padded 2 (5 + hours `quot` 24),
      "T",
      padded 2 (hours `rem` 24),
      ":",
      padded 2 (minutes `rem` 60),
      ":",
      padded 2 (seconds `rem` 60),
      ".",
      padded 3 (ms `rem` 1000),
      "Z"
    ]
  where
    seconds = ms `quot` 1000
    minutes = seconds `quot` 60
    hours = minutes `quot` 60

makeEvent :: State Rng Text
makeEvent = do
  kind <- below 10
  screen <- (\n -> "SCR-" <> padded 6 (1 + n)) <$> below 3000
  T.concat <$> case kind of
    6 -> do
      campaign <- makeCampaign
      pure ["WARN player ", screen, " skipped ", campaign, ": creative is not in the cache"]
    7 -> do
      lost <- below 90_000
      retry <- (1 +) <$> below 5
      pure ["ERROR network ", screen, " lost its connection for ", T.show lost, " ms, retry ", T.show retry]
    _
      | kind < 6 -> do
          campaign <- makeCampaign
          thousands <- below 8
          shown <- T.show . (7800 + thousands * 1000 +) <$> below 400
          load <- T.show . (20 +) <$> below 300
          pure ["INFO player ", screen, " played ", campaign, " for ", shown, " ms, loaded in ", load, " ms"]
      | otherwise -> do
          files <- (1 +) <$> below 40
          size <- nextWord
          etag <- (\word -> T.justifyRight 8 '0' (T.pack (showHex word ""))) <$> nextWord
          pure ["INFO sync ", screen, " fetched ", T.show files, " files, ", T.show size, " bytes, etag ", etag]
  where
    makeCampaign = (\n -> "cmp-" <> padded 3 (1 + n)) <$> below 80

makeLog :: State Rng Bytes
makeLog = do
  text <- encodeUtf8 . T.concat <$> makeLines 0 0
  pure (U.generate logSize (B.index text))
  where
    makeLines time size
      | size >= logSize = pure []
      | otherwise = do
          now <- (time +) <$> below 400
          event <- makeEvent
          let line = T.concat [makeTime now, " ", event, "\n"]
          (line :) <$> makeLines now (size + T.length line)

hashBytes :: Hash -> Bytes -> Hash
hashBytes hash bytes = U.foldl' (\h byte -> add h (fromIntegral byte)) hash bytes `addInt` U.length bytes

main :: IO ()
main = do
  source <- prepared (evalState makeLog (newRng 1))
  run $ \i -> do
    logged <- opaque source
    let start = evalState (below (logSize - textSize + 1)) (newRng (fromIntegral i))
        roundTrip hash n
          | decompress packed blockSize /= block = die ("block " <> show n <> " did not survive")
          | i `rem` 8 == 7 = pure (hashBytes hash packed)
          | otherwise = pure (addInt hash (U.length packed))
          where
            block = U.slice (start + n * blockSize) blockSize logged
            packed = compress block
    hashValue <$> foldM roundTrip newHash [0 .. textSize `quot` blockSize - 1]
