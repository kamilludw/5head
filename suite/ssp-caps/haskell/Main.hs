module Main (main) where

import Control.Monad (foldM, replicateM)
import Control.Monad.ST (ST, runST)
import Control.Monad.State.Strict (State, StateT, evalState, evalStateT)
import Control.Monad.Trans.Class (lift)
import Data.Foldable (fold)
import Data.HashMap.Strict (HashMap)
import Data.HashMap.Strict qualified as HashMap
import Data.IntMap.Strict (IntMap)
import Data.IntMap.Strict qualified as IntMap
import Data.Maybe (fromMaybe)
import Data.Sequence (Seq, (|>))
import Data.Sequence qualified as Seq
import Data.Text (Text)
import Data.Text qualified as T
import Data.Vector (Vector, (!))
import Data.Vector qualified as V
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable (STVector)
import Data.Vector.Unboxed.Mutable qualified as M
import Data.Word (Word32)
import Lib
import Numeric (showHex)

deviceCount, campaignCount, requestCount :: Int
deviceCount = 2000
campaignCount = 60
requestCount = 100_000

hourSeconds, daySeconds, sweepSeconds :: Int
hourSeconds = 3600
daySeconds = 86_400
sweepSeconds = 7200

data Campaign = Campaign {perHour :: Int, perDay :: Int}

-- | When one campaign was shown to one device within the last day, oldest first.
type Servings = Seq Int

-- | By device, then by campaign.
type Caps = HashMap Text (IntMap Servings)

data Verdict = Free | RefusedByHour | RefusedByDay
  deriving stock (Enum)

-- | How often each campaign met with each of the three verdicts, campaign by campaign.
type Tallies s = STVector s Int

-- | Forgets what is older than a day.
expire :: Int -> Servings -> Servings
expire now = Seq.dropWhileL (<= now - daySeconds)

countLastHour :: Int -> Servings -> Int
countLastHour now = Seq.length . Seq.takeWhileR (> now - hourSeconds)

check :: Int -> Text -> Int -> Campaign -> Caps -> (Verdict, Caps)
check now device number campaign caps = case HashMap.lookup device caps >>= IntMap.lookup number of
  Nothing -> (Free, caps)
  Just servings -> (verdict, remaining)
    where
      kept = expire now servings
      verdict
        | Seq.length kept >= campaign.perDay = RefusedByDay
        | countLastHour now kept >= campaign.perHour = RefusedByHour
        | otherwise = Free
      remaining
        | Seq.length kept == Seq.length servings = caps
        | otherwise = HashMap.adjust (IntMap.insert number kept) device caps

countServing :: Int -> Text -> Int -> Caps -> Caps
countServing now device number = HashMap.alter (Just . IntMap.alter (Just . (|> now) . fold) number . fold) device

-- | Drops the servings older than a day, then the campaigns and the devices without any.
sweep :: Int -> Caps -> Caps
sweep now = HashMap.mapMaybe (orNothing IntMap.null . IntMap.mapMaybe (orNothing Seq.null . expire now))
  where
    orNothing :: (a -> Bool) -> a -> Maybe a
    orNothing isEmpty x = if isEmpty x then Nothing else Just x

countServings, countEntries :: Caps -> Int
countServings = HashMap.foldl' (IntMap.foldl' (\n servings -> n + Seq.length servings)) 0
countEntries = HashMap.foldl' (\n campaigns -> n + IntMap.size campaigns) 0

-- | Serves the first candidate that is under its caps.
serve :: Tallies s -> Vector Campaign -> Int -> Text -> [Int] -> Caps -> ST s (Maybe Int, Caps)
serve tallies campaigns now device = go
  where
    go [] caps = pure (Nothing, caps)
    go (number : others) caps = do
      let (verdict, !remaining) = check now device number (campaigns ! number) caps
      M.modify tallies (+ 1) (number * 3 + fromEnum verdict)
      case verdict of
        Free -> pure (Just number, countServing now device number remaining)
        _ -> go others remaining

data Stream = Stream {now :: Int, nextSweep :: Int, caps :: Caps, hash :: Hash}

answer :: Vector Text -> Vector Campaign -> Tallies s -> Stream -> StateT Rng (ST s) Stream
answer devices campaigns tallies stream = do
  now <- (stream.now +) <$> below 5
  device <- (devices !) <$> skewed deviceCount
  count <- (2 +) <$> below 5
  candidates <- replicateM count (skewed campaignCount)
  let Stream {nextSweep, caps = swept, hash} = if now >= stream.nextSweep then sweepAt now stream else stream
  (served, caps) <- lift (serve tallies campaigns now device candidates swept)
  pure $! Stream {now, nextSweep, caps, hash = addInt hash (fromMaybe (-1) served)}

sweepAt :: Int -> Stream -> Stream
sweepAt now stream = Stream {now, nextSweep = stream.nextSweep + sweepSeconds, caps, hash}
  where
    caps = sweep now stream.caps
    dropped = countServings stream.caps - countServings caps
    hash = foldl' addInt stream.hash [dropped, HashMap.size caps, countEntries caps]

-- | An index below @n@; low ones are more likely.
skewed :: (Monad m) => Int -> StateT Rng m Int
skewed n = (\u -> truncate (u * u * fromIntegral n)) <$> float

drawCampaign :: (Monad m) => StateT Rng m Campaign
drawCampaign = do
  perHour <- (1 +) <$> below 3
  perDay <- (perHour +) <$> below 6
  pure Campaign {perHour, perDay}

drawDevice :: State Rng Text
drawDevice = T.concat <$> replicateM 2 (digits <$> nextWord)
  where
    digits word = T.justifyRight 8 '0' (T.pack (showHex word ""))

iteration :: Vector Text -> Word32 -> Word32
iteration devices seed = runST $ flip evalStateT (newRng seed) $ do
  campaigns <- V.replicateM campaignCount drawCampaign
  tallies <- M.replicate (campaignCount * 3) 0
  let start = Stream {now = 0, nextSweep = sweepSeconds, caps = HashMap.empty, hash = newHash}
  end <- foldM (\stream _ -> answer devices campaigns tallies stream) start [1 .. requestCount]
  counts <- U.freeze tallies
  pure (hashValue (U.foldl' addInt end.hash counts))

main :: IO ()
main = do
  ids <- prepared (evalState (V.replicateM deviceCount drawDevice) (newRng 31))
  run $ \i -> do
    devices <- opaque ids
    pure (iteration devices (fromIntegral i))
