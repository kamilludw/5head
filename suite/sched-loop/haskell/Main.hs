module Main (main) where

import Control.DeepSeq (NFData)
import Control.Monad (foldM, replicateM)
import Control.Monad.ST (ST, runST)
import Control.Monad.State.Strict (State, evalState)
import Data.Bits (popCount, shiftL, testBit, (.&.), (.|.))
import Data.Text (Text)
import Data.Vector (Vector, (!))
import Data.Vector qualified as V
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable (STVector)
import Data.Vector.Unboxed.Mutable qualified as M
import Data.Word (Word32)
import GHC.Generics (Generic)
import Lib
import Lib.Pool (Screen (..), categoryCount, makePool)
import Lib.Pool qualified as Pool

slotsPerHour, flightDays, campaignCount :: Int
slotsPerHour = 360
flightDays = 28
campaignCount = 400

-- | Percent of an hour that may be sold; the rest is for house content.
maxSold :: Int
maxSold = 95

-- | Limits what a campaign held back by separation rules can catch up on.
maxCredit :: Int
maxCredit = 300

-- | Slots between two plays of one category.
categoryGap :: Int
categoryGap = 4

house, houseCreatives :: Int
house = 0
houseCreatives = 8

-- | Days as bits, Monday first.
weekPatterns :: U.Vector Int
weekPatterns = U.fromList [0b111_1111, 0b111_1111, 0b001_1111, 0b110_0000]

dayparts :: U.Vector Int
dayparts =
  U.fromList
    [ hourBits 0 24,
      hourBits 6 10,
      hourBits 11 14,
      hourBits 16 20,
      hourBits 7 10 .|. hourBits 16 19,
      hourBits 20 24
    ]

-- | Bits for the hours from the first until the second.
hourBits :: Int -> Int -> Int
hourBits from to = ((1 `shiftL` (to - from)) - 1) `shiftL` from

data Campaign = Campaign
  { number :: Int,
    category :: Int,
    countries :: [Text],
    avoidedVenue :: Text,
    firstDay :: Int,
    lastDay :: Int,
    -- | Bit 0 is Monday.
    weekdays :: Int,
    -- | Bit @h@ is the hour from @h@:00.
    hours :: Int,
    share :: Int,
    spotSlots :: Int,
    gap :: Int,
    creatives :: Int
  }
  deriving stock (Generic)

instance NFData Campaign

drawCampaign :: Int -> State Rng Campaign
drawCampaign number = do
  category <- below categoryCount
  countries <- replicateM 3 ((Pool.countries !) <$> below 12)
  avoidedVenue <- (Pool.venues !) <$> below 16
  firstDay <- below flightDays
  lastDay <- (firstDay + 6 +) <$> below flightDays
  weekdays <- (weekPatterns U.!) <$> below 4
  hours <- (dayparts U.!) <$> below (U.length dayparts)
  share <- (4 +) <$> below 14
  spotSlots <- (1 +) <$> below 3
  gap <- (2 +) <$> below 8
  creatives <- (1 +) <$> below 4
  pure
    Campaign
      { number,
        category,
        countries,
        avoidedVenue,
        firstDay,
        lastDay,
        weekdays,
        hours,
        share,
        spotSlots,
        gap,
        creatives
      }

mayRun :: Campaign -> Screen -> Int -> Bool
mayRun campaign screen day =
  screen.country `elem` campaign.countries
    && campaign.avoidedVenue /= screen.venue
    && not (testBit screen.blockedCategories campaign.category)
    && campaign.firstDay <= day
    && day <= campaign.lastDay
    && testBit campaign.weekdays (day `rem` 7)

openHours :: Screen -> Int
openHours screen = hourBits screen.openHour screen.closeHour

-- | The campaigns booked on the screen, by number.
book :: Vector Campaign -> Screen -> Int -> Vector Campaign
book campaigns screen day = V.fromList (go (U.replicate 24 0) (V.toList campaigns))
  where
    go :: U.Vector Int -> [Campaign] -> [Campaign]
    go _ [] = []
    go !sold (campaign : others)
      | active == 0 || not (mayRun campaign screen day) || soldOut = go sold others
      | otherwise = campaign : go (U.imap sell sold) others
      where
        sell hour n = if testBit active hour then n + campaign.share else n
        active = campaign.hours .&. openHours screen
        soldOut = U.or (U.imap (\hour n -> testBit active hour && n + campaign.share > maxSold) sold)

data Play = Play {slot :: Int, campaign :: Int, creative :: Int}

-- | What changes while the playlist is built: the first three by booking, the last by category.
data Standing s = Standing
  { credits :: STVector s Int,
    -- | First slot at which it may play again.
    readyAt :: STVector s Int,
    plays :: STVector s Int,
    categoryReadyAt :: STVector s Int
  }

-- | The booking that plays next, among the active ones.
nextDue :: Vector Campaign -> Standing s -> U.Vector Int -> Int -> Int -> ST s (Maybe Int)
nextDue booked standing active slot end = fst <$> U.foldM' better (Nothing, -1) active
  where
    better (best, highest) k = do
      credit <- M.read standing.credits k
      if credit <= highest
        then pure (best, highest)
        else do
          let campaign = booked ! k
          readyAt <- M.read standing.readyAt k
          categoryReadyAt <- M.read standing.categoryReadyAt campaign.category
          pure $
            if slot + campaign.spotSlots > end || slot < readyAt || slot < categoryReadyAt
              then (best, highest)
              else (Just k, credit)

-- | Puts the plays of an hour before those of earlier hours, the last one first. Also counts the house plays.
playHour :: Vector Campaign -> Standing s -> ([Play], Int) -> Int -> ST s ([Play], Int)
playHour booked standing (earlier, earlierHousePlays) hour = go (hour * slotsPerHour) earlier earlierHousePlays
  where
    end = (hour + 1) * slotsPerHour
    active = U.filter (\k -> testBit (booked ! k).hours hour) (U.enumFromN 0 (V.length booked))
    earn slots = U.forM_ active $ \k ->
      M.modify standing.credits (\credit -> min maxCredit (credit + (booked ! k).share * slots)) k
    go slot playlist housePlays
      | slot >= end = pure (playlist, housePlays)
      | otherwise =
          nextDue booked standing active slot end >>= \case
            Nothing -> do
              earn 1
              let !play = Play {slot, campaign = house, creative = housePlays `rem` houseCreatives}
              go (slot + 1) (play : playlist) (housePlays + 1)
            Just k -> do
              let campaign = booked ! k
                  next = slot + campaign.spotSlots
              earn campaign.spotSlots
              played <- M.read standing.plays k
              M.write standing.plays k (played + 1)
              M.modify standing.credits (subtract (100 * campaign.spotSlots)) k
              M.write standing.readyAt k (next + campaign.gap)
              M.write standing.categoryReadyAt campaign.category (next + categoryGap)
              let !play = Play {slot, campaign = campaign.number, creative = played `rem` campaign.creatives}
              go next (play : playlist) housePlays

-- | The plays of the day, and how many each booking got.
buildPlaylist :: Screen -> Vector Campaign -> ([Play], U.Vector Int)
buildPlaylist screen booked = runST $ do
  let perBooking = M.replicate (V.length booked) 0
  standing <- Standing <$> perBooking <*> perBooking <*> perBooking <*> M.replicate categoryCount 0
  (playlist, _) <- foldM (playHour booked standing) ([], 0) [screen.openHour .. screen.closeHour - 1]
  plays <- U.freeze standing.plays
  pure (reverse playlist, plays)

-- | By campaign number, over all screens.
data Totals = Totals {soldHundredths :: U.Vector Int, playedSlots :: U.Vector Int, hash :: Hash}

addScreen :: Vector Campaign -> Int -> Totals -> Screen -> Totals
addScreen campaigns day totals screen =
  Totals
    { soldHundredths = U.accum (+) totals.soldHundredths [(c.number, soldTo c) | c <- V.toList booked],
      playedSlots = U.accum (+) totals.playedSlots (zipWith playedBy (V.toList booked) (U.toList plays)),
      hash = foldl' hashPlay totals.hash playlist
    }
  where
    booked = book campaigns screen day
    (playlist, plays) = buildPlaylist screen booked
    soldTo c = c.share * popCount (c.hours .&. openHours screen) * slotsPerHour
    playedBy c n = (c.number, n * c.spotSlots)
    hashPlay hash play = hash `addInt` play.slot `addInt` play.campaign `addInt` play.creative

iteration :: Vector Screen -> Vector Campaign -> State Rng Word32
iteration pool campaigns = do
  day <- (14 +) <$> below 14
  screens <- replicateM 150 ((pool !) <$> below (V.length pool))
  let none = U.replicate (campaignCount + 1) 0
      start = Totals {soldHundredths = none, playedSlots = none, hash = newHash}
      totals = foldl' (addScreen campaigns day) start screens
      hashCampaign hash number =
        hash `addInt` (totals.soldHundredths U.! number) `addInt` (totals.playedSlots U.! number)
  pure (hashValue (foldl' hashCampaign totals.hash [1 .. campaignCount]))

main :: IO ()
main = do
  input <- prepared (makePool 3_000 2, evalState (V.generateM campaignCount (drawCampaign . (+ 1))) (newRng 11))
  run $ \i -> do
    (pool, campaigns) <- opaque input
    pure (evalState (iteration pool campaigns) (newRng (fromIntegral i)))
