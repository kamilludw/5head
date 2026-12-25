module Main (main) where

import Control.DeepSeq (NFData)
import Control.Monad.State.Strict (State, evalState)
import Data.Foldable (fold)
import Data.HashMap.Strict (HashMap)
import Data.HashMap.Strict qualified as HashMap
import Data.HashSet (HashSet)
import Data.HashSet qualified as HashSet
import Data.IntMap.Strict (IntMap)
import Data.IntMap.Strict qualified as IntMap
import Data.Maybe (fromMaybe)
import Data.Ord (comparing)
import Data.Sequence (Seq (..), (|>))
import Data.Sequence qualified as Seq
import Data.Text (Text)
import Data.Text qualified as T
import Data.Traversable (mapAccumM)
import Data.Vector (Vector)
import Data.Vector qualified as V
import Data.Vector.Algorithms.Merge qualified as Merge
import Data.Vector.Unboxed qualified as U
import Data.Word (Word32)
import GHC.Generics (Generic)
import Lib
import Numeric (showHex)

bidCount, noticesPerIteration, campaignCount, reasonCount :: Int
bidCount = 240_000
noticesPerIteration = 200_000
campaignCount = 40
reasonCount = 4

playSeconds :: U.Vector Int
playSeconds = U.fromList [10, 15, 20, 30]

minuteMs, dedupeMs, joinMs :: Int
minuteMs = 60_000
dedupeMs = 10 * minuteMs
joinMs = 15 * minuteMs

data Notice = Notice
  { id :: Text,
    bid :: Text,
    campaign :: Int,
    at :: Int,
    arrivedAt :: Int,
    detail :: Detail
  }
  deriving stock (Generic)

data Detail = Win {priceCents :: Int} | Loss {reason :: Int} | Play {seconds :: Int}
  deriving stock (Generic)

instance NFData Notice

instance NFData Detail

data Sums = Sums
  { wins :: Int,
    spendCents :: Int,
    -- | By reason.
    losses :: U.Vector Int,
    plays :: Int,
    playedSeconds :: Int,
    pairs :: Int,
    pairedCents :: Int,
    -- | From win to play, summed over the pairs.
    delayMs :: Int
  }

noSums :: Sums
noSums =
  Sums
    { wins = 0,
      spendCents = 0,
      losses = U.replicate reasonCount 0,
      plays = 0,
      playedSeconds = 0,
      pairs = 0,
      pairedCents = 0,
      delayMs = 0
    }

-- | By campaign.
type Window = IntMap Sums

-- The pipeline

data Pipeline = Pipeline
  { hash :: Hash,
    lateness :: Int,
    known :: HashSet Text,
    knownByArrival :: Seq Notice,
    -- | By bid: the half of a pair that came first.
    waiting :: HashMap Text Notice,
    waitingByArrival :: Seq Notice,
    -- | By minute.
    windows :: IntMap Window,
    -- | The minutes before this one are closed.
    firstOpen :: Int,
    duplicates :: Int,
    late :: Int,
    -- | By campaign.
    unplayed :: IntMap Int,
    orphaned :: IntMap Int
  }

newPipeline :: Int -> Pipeline
newPipeline lateness =
  Pipeline
    { hash = newHash,
      lateness,
      known = HashSet.empty,
      knownByArrival = Seq.empty,
      waiting = HashMap.empty,
      waitingByArrival = Seq.empty,
      windows = IntMap.empty,
      firstOpen = 0,
      duplicates = 0,
      late = 0,
      unplayed = IntMap.empty,
      orphaned = IntMap.empty
    }

process :: Pipeline -> Notice -> Pipeline
process before notice
  | HashSet.member notice.id p.known = p {duplicates = p.duplicates + 1}
  | minute < p.firstOpen = remembered {late = p.late + 1}
  | otherwise = closeBefore ((notice.at - p.lateness) `quot` minuteMs) (count notice minute remembered)
  where
    p = giveUp (notice.arrivedAt - joinMs) (forgetIds (notice.arrivedAt - dedupeMs) before)
    remembered = p {known = HashSet.insert notice.id p.known, knownByArrival = p.knownByArrival |> notice}
    minute = notice.at `quot` minuteMs

forgetIds :: Int -> Pipeline -> Pipeline
forgetIds limit p = case p.knownByArrival of
  first :<| others
    | first.arrivedAt <= limit ->
        forgetIds limit p {known = HashSet.delete first.id p.known, knownByArrival = others}
  _ -> p

giveUp :: Int -> Pipeline -> Pipeline
giveUp limit p = case p.waitingByArrival of
  first :<| others
    | first.arrivedAt <= limit -> giveUp limit (abandon first p {waitingByArrival = others})
  _ -> p

abandon :: Notice -> Pipeline -> Pipeline
abandon notice p = case HashMap.lookup notice.bid p.waiting of
  -- It may have found its other half since.
  Just held | held.arrivedAt == notice.arrivedAt && held.id == notice.id -> case notice.detail of
    Win {} -> p {waiting, unplayed = increment p.unplayed}
    _ -> p {waiting, orphaned = increment p.orphaned}
  _ -> p
  where
    waiting = HashMap.delete notice.bid p.waiting
    increment = IntMap.insertWith (+) notice.campaign 1

-- | Counts the notice in the window of its minute, and there also the pair it may complete.
count :: Notice -> Int -> Pipeline -> Pipeline
count notice minute p = case notice.detail of
  Win {priceCents} -> joined (\s -> s {wins = s.wins + 1, spendCents = s.spendCents + priceCents})
  Loss {reason} -> p {windows = counted (\s -> s {losses = U.accum (+) s.losses [(reason, 1)]})}
  Play {seconds} -> joined (\s -> s {plays = s.plays + 1, playedSeconds = s.playedSeconds + seconds})
  where
    counted change = IntMap.alter (Just . inWindow change . fold) minute p.windows
    inWindow change = IntMap.alter (Just . change . fromMaybe noSums) notice.campaign
    joined change = case HashMap.lookup notice.bid p.waiting >>= pairUp notice of
      Just (cents, delay) ->
        p {waiting = HashMap.delete notice.bid p.waiting, windows = counted (addPair cents delay . change)}
      Nothing ->
        p
          { waiting = HashMap.insert notice.bid notice p.waiting,
            waitingByArrival = p.waitingByArrival |> notice,
            windows = counted change
          }
    addPair cents delay s =
      s {pairs = s.pairs + 1, pairedCents = s.pairedCents + cents, delayMs = s.delayMs + delay}

-- | The price and the time from win to play, unless they are not a win and a play.
pairUp :: Notice -> Notice -> Maybe (Int, Int)
pairUp a b = case (a.detail, b.detail) of
  (Win {priceCents}, Play {}) -> Just (priceCents, b.at - a.at)
  (Play {}, Win {priceCents}) -> Just (priceCents, a.at - b.at)
  _ -> Nothing

closeBefore :: Int -> Pipeline -> Pipeline
closeBefore minute p
  | minute <= p.firstOpen = p
  | otherwise = p {hash = IntMap.foldlWithKey' hashWindow p.hash due, windows = open, firstOpen = minute}
  where
    (due, open) = IntMap.partitionWithKey (\m _ -> m < minute) p.windows

hashWindow :: Hash -> Int -> Window -> Hash
hashWindow hash minute window = IntMap.foldlWithKey' hashSums (hash `addInt` minute `addInt` IntMap.size window) window
  where
    hashSums h campaign Sums {wins, spendCents, losses, plays, playedSeconds, pairs, pairedCents, delayMs} =
      foldl' addInt (U.foldl' addInt (foldl' addInt h [campaign, wins, spendCents]) losses) rest
      where
        rest = [plays, playedSeconds, pairs, pairedCents, delayMs]

finish :: Pipeline -> Word32
finish open = hashValue (foldl' addInt p.hash (totals ++ concatMap abandoned [0 .. campaignCount - 1]))
  where
    p = closeBefore maxBound open
    totals = [p.duplicates, p.late, HashSet.size p.known, HashMap.size p.waiting]
    abandoned campaign = [IntMap.findWithDefault 0 campaign p.unplayed, IntMap.findWithDefault 0 campaign p.orphaned]

-- The stream

drawDelay :: State Rng Int
drawDelay = do
  percent <- below 100
  below $ if percent < 80 then 2000 else if percent < 97 then 60_000 else 900_000

-- | The notice as it arrives, once or twice.
send :: Notice -> State Rng [Notice]
send notice = do
  arrivedAt <- (notice.at +) <$> drawDelay
  let sent = notice {arrivedAt}
  again <- (== 0) <$> below 20
  if not again
    then pure [sent]
    else do
      long <- (== 0) <$> below 10
      later <- below (if long then 1_200_000 else 60_000)
      pure [sent, notice {arrivedAt = arrivedAt + later}]

-- | Everything there is to know about the bid with this number, and its time.
drawBid :: Int -> Int -> State Rng (Int, [Notice])
drawBid before number = do
  at <- (before +) <$> below 60
  campaign <- (\u -> truncate (u * u * fromIntegral campaignCount)) <$> float
  let bid = T.justifyRight 8 '0' (T.pack (showHex (fromIntegral number * 0x9e3779b1 :: Word32) ""))
      notice kind time detail = Notice {id = bid <> kind, bid, campaign, at = time, arrivedAt = 0, detail}
  wins <- (< 35) <$> below 100
  result <-
    if wins
      then below 900 >>= \n -> send (notice "-win" at Win {priceCents = 100 + n})
      else below reasonCount >>= \reason -> send (notice "-loss" at Loss {reason})
  plays <- if wins then (/= 0) <$> below 10 else (== 0) <$> below 200
  if not plays
    then pure (at, result)
    else do
      playedAt <- (at + 1000 +) <$> below 240_000
      seconds <- (playSeconds U.!) <$> below (U.length playSeconds)
      play <- send (notice "-play" playedAt Play {seconds})
      pure (at, result ++ play)

makeStream :: Vector Notice
makeStream = V.modify (Merge.sortBy (comparing (.arrivedAt))) (V.fromList (concat notices))
  where
    -- The sort is stable, so notices that arrive together keep their order.
    (_, notices) = evalState (mapAccumM drawBid 0 [0 .. bidCount - 1]) (newRng 63)

iteration :: Vector Notice -> State Rng Word32
iteration stream = do
  first <- below (V.length stream - noticesPerIteration)
  lateness <- (30_000 +) <$> below 90_000
  pure (finish (V.foldl' process (newPipeline lateness) (V.slice first noticesPerIteration stream)))

main :: IO ()
main = do
  notices <- prepared makeStream
  run $ \i -> do
    stream <- opaque notices
    pure (evalState (iteration stream) (newRng (fromIntegral i)))
