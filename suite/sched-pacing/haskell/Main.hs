module Main (main) where

import Control.DeepSeq (NFData)
import Control.Monad (foldM, replicateM, unless)
import Control.Monad.State.Strict (State, evalState)
import Data.Bits (testBit)
import Data.HashMap.Strict (HashMap)
import Data.HashMap.Strict qualified as HashMap
import Data.Ord (clamp)
import Data.Text (Text)
import Data.Vector qualified as Lazy
import Data.Vector.Strict (Vector, (!))
import Data.Vector.Strict qualified as V
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable qualified as M
import Data.Word (Word32)
import GHC.Generics (Generic)
import Lib
import Lib.Math (floorDouble)
import Lib.Pool (Screen (..), categoryCount, hourlyImpressions, makePool)
import Lib.Pool qualified as Pool
import Prelude hiding (until)

flightDays, campaignCount :: Int
flightDays = 28
campaignCount = 120

gain, maxCorrection, minRate, maxRate :: Double
gain = 2
maxCorrection = 0.2
minRate = 0.25
maxRate = 4

-- | A screen and what it is expected to deliver, by hour of the week and by day of the week.
data Site = Site {screen :: Screen, hours :: U.Vector Int, days :: U.Vector Int}
  deriving stock (Generic)

instance NFData Site

makeSite :: Screen -> Site
makeSite screen = Site {screen, hours, days = U.generate 7 (\day -> U.sum (U.slice (day * 24) 24 hours))}
  where
    hours = hourlyImpressions screen

data Campaign = Campaign {countries :: [Text], category :: Int, firstDay :: Int, lastDay :: Int, goal :: Int}

mayRun :: [Text] -> Int -> Site -> Bool
mayRun countries category site =
  site.screen.country `elem` countries && not (testBit site.screen.blockedCategories category)

isInFlight :: Int -> Campaign -> Bool
isInFlight day campaign = campaign.firstDay <= day && day <= campaign.lastDay

drawCampaign :: Vector Site -> State Rng Campaign
drawCampaign sites = do
  countries <- replicateM 3 ((Pool.countries Lazy.!) <$> below 12)
  category <- below categoryCount
  firstDay <- below (flightDays - 6)
  lastDay <- (firstDay + 6 +) <$> below (flightDays - 6 - firstDay)
  percent <- (1 +) <$> below 8
  let addSupply total site
        | mayRun countries category site = total + sum [site.days U.! (day `rem` 7) | day <- [firstDay .. lastDay]]
        | otherwise = total
      supply = V.foldl' addSupply 0 sites
  pure Campaign {countries, category, firstDay, lastDay, goal = supply * percent `quot` 100}

-- | Other buyers take a part of a country's impressions before an hour.
data Spike = Spike {until :: Int, taken :: Double}

data Network = Network
  { -- | First hour at which each screen is up again.
    downUntil :: U.Vector Int,
    spikes :: HashMap Text Spike
  }

disturb :: Int -> Network -> State Rng Network
disturb hour network = do
  fails <- (== 0) <$> below 2
  downUntil <-
    if fails
      then do
        failing <- below (U.length network.downUntil)
        hours <- below 60
        pure (network.downUntil U.// [(failing, hour + 4 + hours)])
      else pure network.downUntil
  isSpiking <- (== 0) <$> below 24
  spikes <-
    if isSpiking
      then do
        country <- (Pool.countries Lazy.!) <$> below 12
        hours <- below 10
        taken <- (\u -> 0.4 + u * 0.5) <$> float
        pure (HashMap.insert country Spike {until = hour + 3 + hours, taken} network.spikes)
      else pure network.spikes
  pure Network {downUntil, spikes}

-- | What is fixed at the start of a day.
data Plan = Plan
  { -- | By campaign; 0 for one that isn't in flight.
    aims :: U.Vector Double,
    -- | The lines of each screen: a campaign and its quota.
    quotas :: Vector (U.Vector (Int, Double))
  }

-- | Takes the campaigns that may run on each screen, and what each campaign has served so far.
replan :: Vector Site -> Vector Campaign -> Vector (U.Vector Int) -> U.Vector Int -> Network -> Int -> Plan
replan sites campaigns eligible served network day = Plan {aims, quotas = V.zipWith quotasOf sites running}
  where
    aims = U.generate (V.length campaigns) (\c -> aimOf (campaigns ! c) (served U.! c))
    aimOf campaign servedSoFar
      | isInFlight day campaign =
          fromIntegral (max 0 (campaign.goal - servedSoFar)) / fromIntegral (campaign.lastDay - day + 1)
      | otherwise = 0
    running = V.imap runningOn eligible
    runningOn s some
      | network.downUntil U.! s <= day * 24 = U.filter (\c -> aims U.! c > 0) some
      | otherwise = U.empty
    forecastOf site = site.days U.! (day `rem` 7)
    -- Forecast for today of the screens each campaign can use.
    reachable =
      U.accum (+) (U.replicate (V.length campaigns) 0) $
        [(c, forecastOf site) | (site, some) <- zip (V.toList sites) (V.toList running), c <- U.toList some]
    quotasOf site =
      U.map (\c -> (c, aims U.! c * fromIntegral (forecastOf site) / fromIntegral (reachable U.! c)))

-- | Adds what each campaign serves in the hour.
serve :: Vector Site -> Plan -> Network -> U.Vector Double -> Int -> U.Vector Int -> U.Vector Int
serve sites plan network rates hour = U.modify $ \served -> V.iforM_ sites $ \s site -> do
  let wanted = plan.quotas ! s
      expected = fromIntegral (site.hours U.! (hour `rem` 168))
  unless (expected == 0 || U.null wanted || network.downUntil U.! s > hour) $ do
    let supply = case HashMap.lookup site.screen.country network.spikes of
          Just spike | spike.until > hour -> floorDouble (expected * (1 - spike.taken))
          _ -> expected
        shareOfDay = expected / fromIntegral (site.days U.! (hour `quot` 24 `rem` 7))
        asked = U.map (\(c, quota) -> quota * shareOfDay * rates U.! c) wanted
        total = U.sum asked
        scale = if total > supply then supply / total else 1
    U.zipWithM_ (\(c, _) impressions -> M.modify served (+ truncate (impressions * scale)) c) wanted asked

-- | The rates for the next hour.
steer :: Plan -> U.Vector Int -> Double -> U.Vector Double -> U.Vector Double
steer plan servedToday shareOfDay = U.zipWith3 adjust plan.aims servedToday
  where
    adjust aim served rate
      | aim > 0 = clamp (minRate, maxRate) (rate * (1 + correction))
      | otherwise = rate
      where
        behind = (aim * shareOfDay - fromIntegral served) / aim
        correction = clamp (-maxCorrection, maxCorrection) (gain * behind)

data Today = Today {network :: Network, servedToday :: U.Vector Int, rates :: U.Vector Double}

data Flight = Flight {network :: Network, served :: U.Vector Int, hash :: Hash}

-- | Takes the forecast of the whole network by hour of the week.
playDay :: Vector Site -> U.Vector Int -> Vector Campaign -> Vector (U.Vector Int) -> Flight -> Int -> State Rng Flight
playDay sites networkForecast campaigns eligible flight day = do
  let start = Today {network = flight.network, servedToday = perCampaign 0, rates = perCampaign 1}
  end <- foldM playHour start (zip [day * 24 ..] (U.toList (U.scanl1' (+) today)))
  let served = U.zipWith (+) flight.served end.servedToday
      hashCampaign hash c campaign
        | isInFlight day campaign = hash `addInt` (served U.! c) `addFloat` (end.rates U.! c)
        | otherwise = hash
  pure $! Flight {network = end.network, served, hash = V.ifoldl' hashCampaign flight.hash campaigns}
  where
    perCampaign :: (U.Unbox a) => a -> U.Vector a
    perCampaign = U.replicate (V.length campaigns)
    plan = replan sites campaigns eligible flight.served flight.network day
    today = U.slice (day `rem` 7 * 24) 24 networkForecast
    wholeDay = fromIntegral (U.sum today)
    playHour before (hour, soFar) = do
      network <- disturb hour before.network
      let servedToday = serve sites plan network before.rates hour before.servedToday
          rates = steer plan servedToday (fromIntegral soFar / wholeDay) before.rates
      pure $! Today {network, servedToday, rates}

iteration :: Vector Site -> U.Vector Int -> State Rng Word32
iteration sites networkForecast = do
  campaigns <- V.replicateM campaignCount (drawCampaign sites)
  let runsOn site campaign = mayRun campaign.countries campaign.category site
      eligible = V.map (\site -> U.filter (runsOn site . (campaigns !)) (U.enumFromN 0 campaignCount)) sites
      network = Network {downUntil = U.replicate (V.length sites) 0, spikes = HashMap.empty}
      start = Flight {network, served = U.replicate campaignCount 0, hash = newHash}
  end <- foldM (playDay sites networkForecast campaigns eligible) start [0 .. flightDays - 1]
  let hashGoal hash c campaign = hash `addInt` campaign.goal `addInt` max 0 (campaign.goal - end.served U.! c)
  pure (hashValue (V.ifoldl' hashGoal end.hash campaigns))

main :: IO ()
main = do
  let allSites = V.map makeSite (V.fromLazy (makePool 650 4))
  input <- prepared (allSites, V.foldl1' (U.zipWith (+)) (V.map (.hours) allSites))
  run $ \i -> do
    (sites, networkForecast) <- opaque input
    pure (evalState (iteration sites networkForecast) (newRng (fromIntegral i)))
