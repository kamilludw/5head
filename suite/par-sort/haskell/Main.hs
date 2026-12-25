module Main (main) where

import Control.Concurrent.Async (forConcurrently)
import Control.DeepSeq (NFData)
import Control.Exception (evaluate)
import Control.Monad.State.Strict (State, evalState)
import Data.HashMap.Strict (HashMap)
import Data.HashMap.Strict qualified as HashMap
import Data.List (minimumBy, sortOn)
import Data.Ord (Down (..), comparing)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Vector.Algorithms.Intro qualified as Intro
import Data.Vector.Strict (Vector)
import Data.Vector.Strict qualified as V
import Data.Vector.Unboxed qualified as U
import GHC.Generics (Generic)
import Lib

recordCount, threads, blockSize :: Int
recordCount = 240_000
threads = 4
blockSize = 40_000

data PlayRecord = PlayRecord
  { id :: Int,
    screen :: Text,
    campaign :: Text,
    priceCents :: Int,
    impressions :: Int,
    playedAt :: Int
  }
  deriving stock (Generic)

instance NFData PlayRecord

data Totals = Totals {plays :: Int, impressions :: Int, revenueCents :: Int}

instance Semigroup Totals where
  a <> b =
    Totals
      { plays = a.plays + b.plays,
        impressions = a.impressions + b.impressions,
        revenueCents = a.revenueCents + b.revenueCents
      }

data SortedBlock = SortedBlock {records :: Vector PlayRecord, totals :: HashMap Text Totals}

drawRecord :: Int -> State Rng PlayRecord
drawRecord number = do
  screen <- ("SCR-" <>) . digits 6 <$> below 20_000
  campaign <- (\u -> "cmp-" <> digits 3 (truncate (u * u * 500))) <$> float
  priceCents <- (50 +) <$> below 2000
  impressions <- (1 +) <$> below 400
  playedAt <- (1_790_000_000 +) <$> below 604_800
  pure PlayRecord {id = number, screen, campaign, priceCents, impressions, playedAt}
  where
    digits :: Int -> Int -> Text
    digits size n = T.justifyRight size '0' (T.show n)

-- | Records are sorted by this.
rank :: PlayRecord -> (Down Int, Int, Int)
rank record = (Down record.priceCents, record.playedAt, record.id)

sortBlock :: Vector PlayRecord -> SortedBlock
sortBlock block = SortedBlock {records, totals = V.foldl' addRecord HashMap.empty records}
  where
    records = V.modify (Intro.sortBy (comparing rank)) block
    addRecord totals record =
      HashMap.insertWith (<>) record.campaign Totals {plays = 1, impressions = record.impressions, revenueCents = record.priceCents} totals

-- | Takes the first of the heads of all blocks each time.
merge :: [Vector PlayRecord] -> Vector PlayRecord
merge blocks = V.unfoldrExactN (sum (map V.length blocks)) takeFirst (U.replicate (length blocks) 0)
  where
    takeFirst :: U.Vector Int -> (PlayRecord, U.Vector Int)
    takeFirst taken = (first, taken U.// [(from, taken U.! from + 1)])
      where
        (first, from) = minimumBy (comparing (rank . fst)) [(record, n) | (n, block) <- zip [0 ..] blocks, Just record <- [block V.!? (taken U.! n)]]

hashTotals :: Hash -> (Text, Totals) -> Hash
hashTotals hash (campaign, sums) = hash `addString` campaign `addInt` sums.plays `addInt` sums.impressions `addInt` sums.revenueCents

main :: IO ()
main = do
  records <- prepared (evalState (V.generateM recordCount (drawRecord . (+ 1))) (newRng 1))
  run $ \i -> do
    known <- opaque records
    let start = evalState (below (recordCount - threads * blockSize + 1)) (newRng (fromIntegral i))
    blocks <- forConcurrently [0 .. threads - 1] $ \t ->
      evaluate (sortBlock (V.slice (start + t * blockSize) blockSize known))
    let merged = merge (map (.records) blocks)
        totals = foldl' (HashMap.unionWith (<>)) HashMap.empty (map (.totals) blocks)
        ids = V.foldl' (\hash record -> addInt hash record.id) newHash merged
        names = V.foldl' (\hash record -> hash `addString` record.screen `addString` record.campaign) ids (V.take 1000 merged)
    pure (hashValue (foldl' hashTotals names (sortOn fst (HashMap.toList totals))))
