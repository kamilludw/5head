module Main (main) where

import Control.Monad (replicateM, replicateM_, (>=>))
import Control.Monad.ST (ST, runST)
import Control.Monad.State.Strict (StateT, evalStateT, lift)
import Data.List (foldl1')
import Data.STRef (newSTRef, readSTRef, writeSTRef)
import Data.Vector.Strict qualified as V
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable qualified as M
import Data.Word (Word32)
import Lib hiding (add)
import Lib.Math (floorDouble)

chainCount, priceCount :: Int
chainCount = 500
priceCount = 2000

-- | From a price to a price, in cents. Two rules are composed with '>=>'.
type Rule s = Double -> ST s Double

scale :: Double -> Rule s
scale factor price = pure $! price * factor

add :: Double -> Rule s
add amount price = pure $! price + amount

clamp :: Double -> Double -> Rule s
clamp low high price = pure $! max price low `min` high

roundTo :: Double -> Rule s
roundTo step price = pure $! floorDouble (price / step + 0.5) * step

when :: Double -> Rule s -> Rule s -> Rule s
when threshold above below' price
  | price >= threshold = above price
  | otherwise = below' price

everyNth :: Int -> Rule s -> ST s (Rule s)
everyNth n rule = do
  calls <- newSTRef 0
  pure $ \price -> do
    call <- (+ 1) <$> readSTRef calls
    writeSTRef calls $! call
    if call `rem` n == 0 then rule price else pure price

data Seen = Seen {count :: Double, mean :: Double}

-- | Pulls each price towards the mean of all it has seen.
towardsMean :: Double -> ST s (Rule s)
towardsMean weight = do
  seen <- newSTRef (Seen 0 0)
  pure $ \price -> do
    before <- readSTRef seen
    let count = before.count + 1
        mean = before.mean + (price - before.mean) / count
    writeSTRef seen $! Seen {count, mean}
    pure $! price + (mean - price) * weight

-- | Draws a chain of rules. They keep their state in the 'ST' below.
type Draw s = StateT Rng (ST s)

drawSimpleRule :: Draw s (Rule s)
drawSimpleRule =
  below 4 >>= \case
    0 -> (\u -> scale (0.8 + u * 0.4)) <$> float
    1 -> (\u -> add ((u - 0.4) * 200)) <$> float
    2 -> do
      low <- (\u -> 50 + u * 400) <$> float
      high <- (\u -> low + 200 + u * 1500) <$> float
      pure (clamp low high)
    _ -> (\n -> roundTo (fromIntegral (5 * (1 + n)))) <$> below 10

drawRule :: Draw s (Rule s)
drawRule =
  below 8 >>= \case
    kind | kind == 4 || kind == 5 -> do
      threshold <- (\u -> 200 + u * 1200) <$> float
      above <- drawSimpleRule
      when threshold above <$> drawSimpleRule
    6 -> do
      n <- (2 +) <$> below 9
      drawSimpleRule >>= lift . everyNth n
    7 -> (* 0.5) <$> float >>= lift . towardsMean
    _ -> drawSimpleRule

drawChain :: Draw s (Rule s)
drawChain = do
  size <- (3 +) <$> below 6
  foldl1' (>=>) <$> replicateM size drawRule

iteration :: Word32 -> Word32
iteration seed = runST (evalStateT total (newRng seed))
  where
    total :: Draw s Word32
    total = do
      chains <- V.replicateM chainCount drawChain
      totals <- M.replicate chainCount 0
      replicateM_ priceCount $ do
        !price <- (\u -> 50 + u * 1950) <$> float
        lift . V.iforM_ chains $ \c chain -> do
          result <- chain price
          M.modify totals (+ result) c
      hashValue . U.foldl' addFloat newHash <$> U.freeze totals

main :: IO ()
main = run (pure . iteration . fromIntegral)
