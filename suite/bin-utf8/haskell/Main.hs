module Main (main) where

import Control.Monad (foldM, replicateM)
import Control.Monad.ST (ST)
import Control.Monad.State.Strict (StateT, evalState, evalStateT, lift)
import Data.Vector.Unboxed (Vector)
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable (STVector)
import Data.Vector.Unboxed.Mutable qualified as M
import Data.Word (Word32, Word8)
import Lib
import Utf

sourceSize, windowSize, classCount :: Int
sourceSize = 12_000_000
windowSize = 4_000_000
classCount = 11

drawRun :: (Monad m) => StateT Rng m [Word32]
drawRun = do
  kind <- below 20
  let (shortest, sizes, first, count)
        | kind < 12 = (4, 12, 0x20, 95)
        | kind < 16 = (1, 4, 0x80, 0x780)
        | kind < 19 = (1, 6, 0x800, 0xf000)
        | otherwise = (1, 3, 0x10000, 0x100000)
  size <- (shortest +) <$> below sizes
  replicateM size (fromIntegral . skipSurrogates . (first +) <$> below count)
  where
    skipSurrogates :: Int -> Int
    skipSurrogates codePoint
      | codePoint >= 0xd800 && codePoint < 0x10000 = codePoint + 0x800
      | otherwise = codePoint

drawDamage :: (Monad m) => StateT Rng m [Word8]
drawDamage =
  below 8 >>= \case
    0 -> sequence [continuation]
    1 -> sequence [pure 0xe1, continuation]
    2 -> sequence [pure 0xf1, continuation, continuation]
    3 -> sequence [pure 0xc0, continuation]
    4 -> sequence [pure 0xe0, between 0x80 32, continuation]
    5 -> sequence [pure 0xed, between 0xa0 32, continuation]
    6 -> sequence [pure 0xf4, between 0x90 48, continuation, continuation]
    _ -> sequence [between 0xf5 11]
  where
    continuation = between 0x80 64
    between first count = fromIntegral . (first +) <$> below count

makeSource :: Bytes
makeSource = U.create $ do
  -- A run has at most 18 bytes, damage at most 4.
  out <- M.new (sourceSize + 22)
  size <- evalStateT (makeRuns out 0) (newRng 1)
  pure (M.take size out)

makeRuns :: STVector s Word8 -> Int -> StateT Rng (ST s) Int
makeRuns out at
  | at >= sourceSize = pure at
  | otherwise = do
      afterRun <- drawRun >>= lift . foldM (putUtf8 out) at
      damaged <- below 8
      damage <- if damaged == 0 then drawDamage else pure []
      lift (foldM put afterRun damage) >>= makeRuns out
  where
    put next byte = (next + 1) <$ M.write out next byte

classOf :: Word32 -> Int
classOf codePoint
  | codePoint == 0x20 = 0
  | codePoint >= 0x30 && codePoint <= 0x39 = 1
  | codePoint >= 0x41 && codePoint <= 0x5a = 2
  | codePoint >= 0x61 && codePoint <= 0x7a = 3
  | codePoint < 0x80 = 4
  | codePoint < 0x100 = 5
  | codePoint < 0x800 = 6
  | codePoint == replacement = 7
  | codePoint >= 0xe000 && codePoint <= 0xf8ff = 8
  | codePoint < 0x10000 = 9
  | otherwise = 10

countClasses :: Vector Word32 -> Vector Int
countClasses = U.accumulate (+) (U.replicate classCount 0) . U.map (\codePoint -> (classOf codePoint, 1))

hashBytes :: Hash -> Bytes -> Hash
hashBytes hash bytes = U.foldl' (\h byte -> add h (fromIntegral byte)) hash bytes `addInt` U.length bytes

main :: IO ()
main = do
  source <- prepared makeSource
  run $ \i -> do
    bytes <- opaque source
    let start = evalState (below (sourceSize - windowSize + 1)) (newRng (fromIntegral i))
        decoded = decodeUtf8 (U.slice start windowSize bytes)
        counts = countClasses decoded.codePoints
        utf16 = encodeUtf16 decoded.codePoints
        utf8 = utf16ToUtf8 utf16
        counted = U.foldl' addInt (newHash `addInt` decoded.replacements) counts `addInt` U.length utf16
    pure (hashValue (if i `rem` 8 == 7 then hashBytes counted utf8 else addInt counted (U.length utf8)))
