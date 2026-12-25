module Main (main) where

import Control.Monad (foldM)
import Control.Monad.State.Strict (State, evalState)
import Data.Maybe (isJust, mapMaybe)
import Data.Vector.Algorithms.Intro qualified as Intro
import Data.Vector.Strict (Vector)
import Data.Vector.Strict qualified as V
import Data.Vector.Unboxed qualified as U
import Lib
import Lib.Math (exp)
import Prelude hiding (exp)

campaignCount, pathCount :: Int
campaignCount = 16
pathCount = 1000

weekdays :: U.Vector Double
weekdays = U.fromList [0.9, 0.95, 1, 1.05, 1.2, 1.1, 0.8]

data Campaign = Campaign
  { days :: Int,
    -- | Ad breaks on offer on an average day.
    breaks :: Double,
    winRate :: Double,
    outageRate :: Double,
    goal :: Int,
    dailyCap :: Int
  }

data Path = Path
  { -- | Plays delivered by the end of each week.
    weekly :: U.Vector Int,
    -- | The day on which the goal was reached, from 1.
    finishedOn :: Maybe Int
  }

data Forecast = Forecast
  { percentiles :: [Int],
    onGoal :: Int,
    finishingDays :: Int,
    mean :: Double,
    deviation :: Double
  }

drawCampaign :: State Rng Campaign
drawCampaign = do
  days <- (\weeks -> 7 * (1 + weeks)) <$> below 4
  breaks <- (\u -> 6 + u * 20) <$> float
  winRate <- (\u -> 0.2 + u * 0.4) <$> float
  outageRate <- (* 0.05) <$> float
  ambition <- (\u -> 0.8 + u * 0.3) <$> float
  let goal = floor (fromIntegral days * breaks * winRate * ambition)
      dailyCap = ceiling (fromIntegral goal * 1.5 / fromIntegral days :: Double)
  pure Campaign {days, breaks, winRate, outageRate, goal, dailyCap}

simulate :: Campaign -> State Rng Path
simulate campaign = do
  demand <- (\u -> 0.75 + u * 0.5) <$> float
  let go !day !delivered !finishedOn weekly
        | day == campaign.days = pure $! Path {weekly = U.fromList (reverse weekly), finishedOn}
        | delivered == campaign.goal = next delivered finishedOn
        | otherwise = do
            won <- playDay campaign demand day delivered
            let total = delivered + won
            next total (if total == campaign.goal then Just (day + 1) else Nothing)
        where
          next !total finished = go (day + 1) total finished (if day `rem` 7 == 6 then total : weekly else weekly)
  go 0 0 Nothing []

-- | The plays that a day adds to what has been delivered.
playDay :: Campaign -> Double -> Int -> Int -> State Rng Int
playDay campaign demand day delivered = do
  isOutage <- (< campaign.outageRate) <$> float
  let average = campaign.breaks * weekdays U.! (day `rem` 7) * demand
      isBehind = delivered * campaign.days < campaign.goal * day
      rate = if isBehind then min 0.95 (campaign.winRate * 1.3) else campaign.winRate
  offered <- poisson (if isOutage then average * 0.25 else average)
  won <- binomial offered rate
  pure $! won `min` campaign.dailyCap `min` (campaign.goal - delivered)

poisson :: Double -> State Rng Int
poisson average = float >>= go 0
  where
    limit = exp (-average)
    go !count !chance
      | chance > limit = float >>= go (count + 1) . (chance *)
      | otherwise = pure count

power :: Double -> Int -> Double
power = go 1
  where
    go :: Double -> Double -> Int -> Double
    go !result !square !n
      | n == 0 = result
      | odd n = go (result * square) (square * square) (n `quot` 2)
      | otherwise = go result (square * square) (n `quot` 2)

-- | The number of successes in @n@ trials, by inversion.
binomial :: Int -> Double -> State Rng Int
binomial n p = go 0 (power (1 - p) n) <$> float
  where
    odds = p / (1 - p)
    go :: Int -> Double -> Double -> Int
    go !successes !chance !u
      | u > chance && successes < n = go more (chance * (fromIntegral (n + 1) * odds / fromIntegral more - odds)) (u - chance)
      | otherwise = successes
      where
        more = successes + 1

forecast :: Campaign -> State Rng Forecast
forecast campaign = summarise <$> V.replicateM pathCount (simulate campaign)
  where
    weeks = campaign.days `quot` 7
    summarise :: Vector Path -> Forecast
    summarise paths =
      Forecast
        { percentiles = concatMap (percentilesOf . playsBy) [0 .. weeks - 1],
          onGoal = V.length (V.filter (isJust . (.finishedOn)) paths),
          finishingDays = sum (mapMaybe (.finishedOn) (V.toList paths)),
          mean,
          deviation = sqrt (squares / fromIntegral pathCount)
        }
      where
        playsBy week = V.convert (V.map (\path -> path.weekly U.! week) paths)
        plays = playsBy (weeks - 1)
        mean = fromIntegral (U.sum plays) / fromIntegral pathCount
        squares = U.foldl' (\total n -> total + (fromIntegral n - mean) * (fromIntegral n - mean)) 0 plays

percentilesOf :: U.Vector Int -> [Int]
percentilesOf plays = [sorted U.! (pathCount * percentile `quot` 100 - 1) | percentile <- [10, 50, 90]]
  where
    sorted = U.modify Intro.sort plays

addCampaign :: Hash -> Int -> State Rng Hash
addCampaign hash _ = do
  campaign <- drawCampaign
  result <- forecast campaign
  let counts = foldl' addInt hash ([campaign.goal] ++ result.percentiles ++ [result.onGoal, result.finishingDays])
  pure $! counts `addFloat` result.mean `addFloat` result.deviation

main :: IO ()
main = run $ \i -> pure (hashValue (evalState (foldM addCampaign newHash [1 .. campaignCount]) (newRng (fromIntegral i))))
