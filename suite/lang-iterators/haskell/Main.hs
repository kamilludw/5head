module Main (main) where

import Control.Monad (replicateM)
import Control.Monad.State.Strict (State, evalState)
import Data.Bits (shiftR, xor)
import Data.Word (Word32)
import Lib

data Query = Query {seed :: Word32, first :: Word32, size :: Int, end :: Word32}

main :: IO ()
main = run (pure . iteration . fromIntegral)

iteration :: Word32 -> Word32
iteration seed = hashValue (foldl' answer newHash queries)
  where
    queries = evalState (replicateM 400 drawQuery) (newRng seed)

drawQuery :: State Rng Query
drawQuery = do
  seed <- nextWord
  first <- fromIntegral <$> below 1_000_000
  size <- (8 +) <$> below 17
  end <- (50_000 +) . fromIntegral <$> below 100_000
  pure Query {seed, first, size, end}

answer :: Hash -> Query -> Hash
answer hash query =
  hash
    `add` audienceBlocks query.seed query.first query.size
    `add` openHours query.seed
    `add` bidsInWindow query.seed query.first query.end

-- | Up to, not including, the second number.
range :: Word32 -> Word32 -> [Word32]
range from to = [from .. to - 1]

-- | The last chunk may be shorter.
chunk :: Int -> [a] -> [[a]]
chunk _ [] = []
chunk size items = block : chunk size rest
  where
    (block, rest) = splitAt size items

-- | A scrambled number.
mix :: Word32 -> Word32 -> Word32
mix seed n = h `xor` (h `shiftR` 15)
  where
    h = (n `xor` seed) * 0x9e3779b1

roll :: Word32 -> Word32 -> Word32
roll total n = total * 31 + n

audienceBlocks :: Word32 -> Word32 -> Int -> Word32
audienceBlocks seed first size = foldl' roll 0 (map sum (chunk size audience))
  where
    audience = map (`rem` 1000) (filter (\h -> h `rem` 10 < 7) (map (mix seed) (range first (first + 4000))))

openHours :: Word32 -> Word32
openHours seed = sum (filter (>= 50) (concatMap hours (range 0 250)))
  where
    hours screen = [mix seed (screen * 24 + hour) `rem` 500 | hour <- range (5 + screen `rem` 4) (20 + screen `rem` 5)]

bidsInWindow :: Word32 -> Word32 -> Word32 -> Word32
bidsInWindow seed first end = foldl' (\total (time, bid) -> roll total (time `xor` bid)) 0 kept
  where
    times = takeWhile (< end) (map (\n -> n * 50 + mix seed n `rem` 50) (range 0 1_000_000))
    bids = map (\n -> 100 + mix seed n `rem` 900) (range first (first + 1_000_000))
    kept = filter (\(time, bid) -> (time + bid) `rem` 3 /= 0) (zip times bids)
