module Main (main) where

import Control.Concurrent.Async (mapConcurrently_, wait, withAsync)
import Control.Concurrent.STM (TBQueue, atomically, newTBQueueIO, readTBQueue, writeTBQueue)
import Control.Exception (evaluate)
import Control.Monad (forM_, replicateM)
import Control.Monad.State.Strict (State, evalState)
import Data.Bits (xor)
import Data.HashMap.Strict qualified as HashMap
import Data.HashSet qualified as HashSet
import Data.List (sortOn)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Traversable (mapAccumM)
import Data.Vector (Vector, (!))
import Data.Vector qualified as V
import Data.Word (Word32)
import Lib
import Lib.Pool (Screen (..), makePool)
import Numeric.Natural (Natural)
import Stages

screenCount, logBlocks, roundBlocks, enricherCount :: Int
screenCount = 5000
logBlocks = 600
roundBlocks = 240
enricherCount = 2

queueSize :: Natural
queueSize = 4

-- | Blocks of lines, as text.
makeLog :: Vector Screen -> Vector Text
makeLog screens = V.fromList (snd (evalState (mapAccumM makeBlock 1_790_000_000 [1 .. logBlocks]) (newRng 3)))
  where
    makeBlock time _ = fmap (T.intercalate "\n") <$> mapAccumM (\before _ -> makeLine screens before) time [1 .. blockLines]

-- | A line, after its time. The argument is the time of the line before.
makeLine :: Vector Screen -> Int -> State Rng (Int, Text)
makeLine screens before = do
  time <- (before +) <$> below 6
  drawn <- (\u -> screens ! truncate (u * u * fromIntegral screenCount)) <$> float
  campaign <- campaignName <$> below campaignCount
  shownMs <- (1000 +) <$> below 14_000
  status <- (\n -> if n == 0 then "failed" else "ok") <$> below 50
  damage <- below 60
  let screen = if damage == 2 then "SCR-999999" else drawn.code
      signature = sign screen campaign time shownMs `xor` (if damage == 1 then 1 else 0)
      line = T.intercalate "|" [T.show time, screen, campaign, T.show shownMs, status, formatSignature signature]
  kept <- if damage == 0 then below (T.length line) else pure (T.length line)
  pure (time, T.take kept line)

-- | A queue ends with 'Nothing' from each of its senders.
type Queue a = TBQueue (Maybe a)

-- | Evaluates the batch first, so that the work isn't left to the receiver.
send :: Queue a -> a -> IO ()
send queue batch = evaluate batch >>= atomically . writeTBQueue queue . Just

close :: Queue a -> IO ()
close queue = atomically (writeTBQueue queue Nothing)

-- | The blocks are texts with their numbers.
runPipeline :: Tables -> [(Int, Text)] -> IO Totals
runPipeline tables blocks = do
  toEnrichers <- replicateM enricherCount (newTBQueueIO queueSize)
  toAggregator <- newTBQueueIO queueSize
  let parseAll = do
        forM_ (zip blocks (cycle toEnrichers)) $ \((block, text), queue) -> send queue (parseBlock block text)
        mapM_ close toEnrichers
      enrichFrom queue =
        atomically (readTBQueue queue) >>= \case
          Just batch -> send toAggregator (enrich tables batch) >> enrichFrom queue
          Nothing -> close toAggregator
      aggregate :: Int -> Totals -> IO Totals
      aggregate 0 !totals = pure totals
      aggregate senders !totals =
        atomically (readTBQueue toAggregator) >>= \case
          Just batch -> aggregate senders (addBatch totals batch)
          Nothing -> aggregate (senders - 1) totals
  withAsync (aggregate enricherCount emptyTotals) $ \aggregator -> do
    mapConcurrently_ id (parseAll : map enrichFrom toEnrichers)
    wait aggregator

hashTotals :: Totals -> Word32
hashTotals totals = hashValue (foldl' hashCampaign (foldl' hashPlace rejected (sortOn fst (HashMap.toList totals.places))) (sortOn fst (HashMap.toList totals.campaigns)))
  where
    rejected = newHash `addInt` totals.rejects.unreadable `addInt` totals.rejects.forged `addInt` totals.rejects.unknown
    hashPlace hash (key, place) =
      foldl' addInt (hash `addString` key) [place.plays, place.qualified, place.impressions, place.revenueCents]
    hashCampaign hash (name, campaign) =
      foldl' addInt (hash `addString` name `addString` campaign.advertiser) [campaign.plays, campaign.revenueCents, HashSet.size campaign.screens, campaign.lastPlay.id]
        `addString` campaign.lastPlay.screen

main :: IO ()
main = do
  let pool = makePool screenCount 1
  blocks <- prepared (makeLog pool)
  tables <- prepared (makeTables pool)
  run $ \i -> do
    (known, knownBlocks) <- opaque (tables, blocks)
    let first = evalState (below (logBlocks - roundBlocks + 1)) (newRng (fromIntegral i))
    hashTotals <$> runPipeline known [(block, knownBlocks ! block) | block <- [first .. first + roundBlocks - 1]]
