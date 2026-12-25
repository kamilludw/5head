module Main (main) where

import Control.DeepSeq (NFData)
import Control.Monad (replicateM)
import Control.Monad.State.Strict (State, evalState)
import Data.Foldable (asum)
import Data.HashMap.Strict (HashMap)
import Data.HashMap.Strict qualified as HashMap
import Data.List (findIndex, sortOn)
import Data.Maybe (isJust)
import Data.Ord (Down (..), comparing)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Vector (Vector, (!))
import Data.Vector qualified as V
import Data.Vector.Algorithms.Intro qualified as Intro
import Data.Vector.Unboxed qualified as U
import Data.Word (Word32)
import GHC.Generics (Generic)
import Lib
import Lib.Math (exp)
import Lib.Pool (countries, venues)
import Prelude hiding (exp)

dayCount, auctionsPerDay, blockCount, levelCount :: Int
dayCount = 28
auctionsPerDay = 10_000
blockCount = 6
levelCount = 4

data Auction = Auction
  { country :: Text,
    venue :: Text,
    block :: Int,
    floorCents :: Int,
    -- | 0 if nobody bid.
    highest :: Int,
    -- | 0 if fewer than two bid.
    second :: Int
  }
  deriving stock (Generic)

instance NFData Auction

-- | The highest and the second bids of some auctions.
data Segment = Segment {auctions :: Int, highest :: [Int], second :: [Int]}

data Floor = Floor {auctions :: Int, cents :: Int, expected :: Double}

data Takings = Takings {sold :: Int, cents :: Int}

data Replay = Replay
  { auctions :: Int,
    learnt :: Takings,
    old :: Takings,
    -- | How many auctions got their floor from the n-th of their segments.
    levels :: U.Vector Int
  }

-- Learning

-- | The segments of an auction, from fine to coarse. All are built, also where the first is enough.
keys :: Auction -> [Text]
keys auction = [finest, pair, auction.country, "all"]
  where
    !pair = T.concat [auction.country, "|", auction.venue]
    !finest = T.concat [auction.country, "|", auction.venue, "|", T.show auction.block]

groupBySegment :: Vector (Vector Auction) -> HashMap Text Segment
groupBySegment = V.foldl' (V.foldl' insert) HashMap.empty
  where
    insert segments auction
      | auction.highest == 0 = segments
      | otherwise = foldl' (flip (HashMap.alter (Just . push auction))) segments (keys auction)
    push auction Nothing = Segment {auctions = 1, highest = [auction.highest], second = [auction.second]}
    push auction (Just Segment {auctions, highest, second}) =
      Segment {auctions = auctions + 1, highest = auction.highest : highest, second = auction.second : second}

-- | The floor that would have earned the most.
bestFloor :: Segment -> Floor
bestFloor segment = go 0 0 0 0 0
  where
    highest = descending segment.highest
    second = descending segment.second
    descending = U.modify (Intro.sortBy (comparing Down)) . U.fromListN segment.auctions
    go :: Int -> Int -> Int -> Int -> Int -> Floor
    go n paidSecond secondSum best cents
      | n == segment.auctions =
          Floor {auctions = n, cents, expected = fromIntegral best / fromIntegral n}
      | paidSecond < segment.auctions && second U.! paidSecond >= floorCents =
          go n (paidSecond + 1) (secondSum + second U.! paidSecond) best cents
      -- Among equal bids only the last counts every sale; those before it come out lower and do no harm.
      | revenue >= best = go n' paidSecond secondSum revenue floorCents
      | otherwise = go n' paidSecond secondSum best cents
      where
        n' = n + 1
        floorCents = highest U.! n
        revenue = secondSum + floorCents * (n' - paidSecond)

learn :: Int -> HashMap Text Segment -> HashMap Text Floor
learn least = HashMap.mapMaybe $ \segment ->
  if segment.auctions < least then Nothing else Just (bestFloor segment)

-- Replaying

sell :: Auction -> Int -> Takings -> Takings
sell auction floorCents takings
  | auction.highest < floorCents = takings
  | otherwise = Takings {sold = takings.sold + 1, cents = takings.cents + max auction.second floorCents}

replay :: HashMap Text Floor -> Vector Auction -> HashMap Text Replay
replay floors = V.foldl' (\replays auction -> HashMap.adjust (count auction) auction.country replays) start
  where
    start = HashMap.fromList [(country, nothing) | country <- V.toList countries]
    nothing = Replay {auctions = 0, learnt = Takings 0 0, old = Takings 0 0, levels = U.replicate levelCount 0}
    count auction Replay {auctions, learnt, old, levels} =
      Replay
        { auctions = auctions + 1,
          learnt = sell auction (maybe auction.floorCents (.cents) found) learnt,
          old = sell auction auction.floorCents old,
          levels = U.accum (+) levels [(level, 1) | Just level <- [findIndex isJust offers]]
        }
      where
        offers = map (`HashMap.lookup` floors) (keys auction)
        found = asum offers

-- Setup

data Market = Market {countryWorth :: U.Vector Double, venueWorth :: U.Vector Double, blockWorth :: U.Vector Double}

drawMarket :: State Rng Market
drawMarket = do
  countryWorth <- U.replicateM (V.length countries) ((\n -> fromIntegral (80 + n)) <$> below 240)
  venueWorth <- U.replicateM (V.length venues) ((0.5 +) <$> float)
  blockWorth <- U.replicateM blockCount ((\u -> 0.6 + u * 0.8) <$> float)
  pure Market {countryWorth, venueWorth, blockWorth}

drawAuction :: Market -> Int -> State Rng Auction
drawAuction market day = do
  country <- skewed (V.length countries)
  venue <- skewed (V.length venues)
  block <- below blockCount
  floorCents <- (30 +) <$> below 100
  let worth =
        market.countryWorth U.! country
          * market.venueWorth U.! venue
          * market.blockWorth U.! block
          * (1 + 0.01 * fromIntegral day)
  bidders <- below 7
  (highest, second) <- foldl' keepTwo (0, 0) <$> replicateM bidders (drawBid worth)
  pure Auction {country = countries ! country, venue = venues ! venue, block, floorCents, highest, second}
  where
    skewed n = (\u -> truncate (u * u * fromIntegral n)) <$> float
    keepTwo (highest, second) bid
      | bid > highest = (bid, highest)
      | bid > second = (highest, bid)
      | otherwise = (highest, second)

drawBid :: Double -> State Rng Int
drawBid worth = do
  a <- float
  b <- float
  c <- float
  d <- float
  pure (floor (worth * exp ((a + b + c + d - 2) * 0.9)))

drawHistory :: State Rng (Vector (Vector Auction))
drawHistory = do
  market <- drawMarket
  V.generateM dayCount (V.replicateM auctionsPerDay . drawAuction market)

-- The iteration

hashFloor :: Hash -> (Text, Floor) -> Hash
hashFloor hash (key, best) = hash `addString` key `addInt` best.auctions `addInt` best.cents `addFloat` best.expected

hashReplay :: Hash -> Replay -> Hash
hashReplay hash Replay {auctions, learnt, old, levels} = foldl' addInt hash numbers `addFloat` lift
  where
    numbers = [auctions, learnt.sold, learnt.cents, old.sold, old.cents] ++ U.toList levels
    lift = if old.cents == 0 then 0 else fromIntegral learnt.cents / fromIntegral old.cents - 1

iteration :: Vector (Vector Auction) -> State Rng Word32
iteration history = do
  day <- (14 +) <$> below 14
  learningDays <- (7 +) <$> below 8
  least <- (60 +) <$> below 240
  let segments = groupBySegment (V.slice (day - learningDays) learningDays history)
      floors = learn least segments
      counted = newHash `addInt` HashMap.size segments `addInt` HashMap.size floors
      learnt = foldl' hashFloor counted (sortOn fst (HashMap.toList floors))
      replays = replay floors (history ! day)
  pure (hashValue (V.foldl' (\hash country -> hashReplay hash (replays HashMap.! country)) learnt countries))

main :: IO ()
main = do
  days <- prepared (evalState drawHistory (newRng 91))
  run $ \i -> do
    history <- opaque days
    pure (evalState (iteration history) (newRng (fromIntegral i)))
