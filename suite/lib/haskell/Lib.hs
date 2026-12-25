-- | What every suite project shares; see suite/CONTRACT.md.
module Lib
  ( run,
    prepared,
    opaque,
    Rng,
    newRng,
    nextWord,
    below,
    float,
    Hash,
    newHash,
    hashValue,
    add,
    addInt,
    addFloat,
    addString,
    addBytes,
  )
where

import Control.DeepSeq (NFData, force)
import Control.Exception (evaluate)
import Control.Monad.State.Strict (StateT, state)
import Data.Bits (shiftL, shiftR, xor)
import Data.ByteString (ByteString)
import Data.ByteString qualified as B
import Data.Text (Text)
import Data.Text qualified as T
import Data.Word (Word32)
import GHC.Clock (getMonotonicTimeNSec)
import GHC.Float (castDoubleToWord64)
import Numeric (showHex)
import System.Environment (getArgs)

-- | Times the iteration for as many rounds as the first argument says and prints the result as one JSON line.
run :: (Int -> IO Word32) -> IO ()
run iteration = do
  args <- getArgs
  let rounds = case args of
        n : _ -> read n
        [] -> 10 :: Int
  results <- mapM timed [0 .. rounds - 1]
  let checksum = showHex (hashValue (foldl' add newHash (map fst results))) ""
  putStrLn $
    concat
      ["{\"checksum\":\"", replicate (8 - length checksum) '0', checksum, "\",\"iterationsMs\":", show (map snd results), "}"]
  where
    timed :: Int -> IO (Word32, Double)
    timed i = do
      start <- getMonotonicTimeNSec
      result <- iteration i >>= evaluate
      end <- getMonotonicTimeNSec
      ms <- evaluate (fromIntegral (end - start) / 1e6)
      pure (result, ms)

-- | Evaluates the input to the end, so that no round pays for it.
prepared :: (NFData a) => a -> IO a
prepared = evaluate . force

-- | Returns its argument in a way the compiler can't see through. What a round derives from it is worked out again in
-- every round. Without it GHC may move work that doesn't depend on the round's number out of the loop and do it once.
opaque :: a -> IO a
opaque = pure
{-# NOINLINE opaque #-}

-- | xorshift32
newtype Rng = Rng Word32

newRng :: Word32 -> Rng
-- Spread small seeds, and avoid the one state xorshift never leaves.
newRng seed = Rng (max 1 ((seed + 1) * 0x9e3779b1))

nextWord :: (Monad m) => StateT Rng m Word32
nextWord = state $ \(Rng s0) ->
  let s1 = s0 `xor` (s0 `shiftL` 13)
      s2 = s1 `xor` (s1 `shiftR` 17)
      s3 = s2 `xor` (s2 `shiftL` 5)
   in s3 `seq` (s3, Rng s3)

-- | An integer in @[0, n)@.
below :: (Monad m) => Int -> StateT Rng m Int
below n = do
  word <- nextWord
  pure $! fromIntegral (word `rem` fromIntegral n)

-- | A double in @[0, 1)@.
float :: (Monad m) => StateT Rng m Double
float = do
  word <- nextWord
  pure $! fromIntegral word / 4294967296

-- | FNV-1a over 32-bit words.
newtype Hash = Hash Word32

newHash :: Hash
newHash = Hash 0x811c9dc5

hashValue :: Hash -> Word32
hashValue (Hash h) = h

add :: Hash -> Word32 -> Hash
add (Hash h) n = Hash ((h `xor` n) * 0x01000193)

-- | The low 32 bits.
addInt :: Hash -> Int -> Hash
addInt hash n = add hash (fromIntegral n)

-- | The exact bits.
addFloat :: Hash -> Double -> Hash
addFloat hash x = hash `add` fromIntegral (bits `shiftR` 32) `add` fromIntegral bits
  where
    bits = castDoubleToWord64 x

-- | Every code point, then their number.
addString :: Hash -> Text -> Hash
addString hash text = T.foldl' (\h c -> addInt h (fromEnum c)) hash text `addInt` T.length text

-- | Every byte, then their number.
addBytes :: Hash -> ByteString -> Hash
addBytes hash bytes = B.foldl' (\h byte -> add h (fromIntegral byte)) hash bytes `addInt` B.length bytes
