module Main (main) where

import Control.Monad.ST (ST, runST)
import Control.Monad.State.Strict (State, evalState)
import Data.Vector (Vector, (!))
import Data.Vector qualified as V
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable (MVector)
import Data.Vector.Unboxed.Mutable qualified as M
import Data.Word (Word32)
import Lib
import Lib.Math (cos, floorDouble, ln)
import Lib.Pool (Screen (..), hourlyImpressions, makePool)
import Prelude hiding (cos)

screens, perIteration, week, history, training :: Int
screens = 3000
perIteration = 300
week = 168
history = 6 * week
training = 5 * week

type Series = U.Vector Double

data Smoothing = Smoothing {alpha :: Double, beta :: Double, gamma :: Double}

data Model = Model {level :: Double, trend :: Double, season :: Series}

data Forecast = Forecast {chosen :: Int, lowestError :: Double, hours :: Series}

candidates :: Vector Smoothing
candidates =
  V.fromList
    [Smoothing {alpha, beta, gamma} | alpha <- [0.05, 0.2, 0.5], beta <- [0, 0.01], gamma <- [0.1, 0.4]]

mean :: Series -> Double
mean values = U.sum values / fromIntegral (U.length values)

fit :: Series -> Smoothing -> Model
fit actual smoothing = runST $ do
  season <- U.thaw (U.imap (\hour y -> y - (firstMean + trend * (fromIntegral hour - middle))) (U.take week actual))
  (level, lastTrend) <- smooth actual smoothing season (firstMean + trend * middle) trend
  Model level lastTrend <$> U.freeze season
  where
    middle = fromIntegral (week - 1) / 2
    firstMean = mean (U.take week actual)
    trend = (mean (U.slice week week actual) - firstMean) / fromIntegral week

-- | Goes through all weeks but the first, and returns the last level and trend.
smooth :: Series -> Smoothing -> MVector s Double -> Double -> Double -> ST s (Double, Double)
smooth actual Smoothing {alpha, beta, gamma} season = go week
  where
    go t level trend
      | t == U.length actual = pure (level, trend)
      | otherwise = do
          let y = actual U.! t
              hour = t `rem` week
          seasonal <- M.read season hour
          let nextLevel = alpha * (y - seasonal) + (1 - alpha) * (level + trend)
              nextTrend = beta * (nextLevel - level) + (1 - beta) * trend
          M.write season hour (gamma * (y - nextLevel) + (1 - gamma) * seasonal)
          go (t + 1) nextLevel nextTrend

nextWeek :: Model -> Series
nextWeek Model {level, trend, season} =
  U.imap (\hour seasonal -> max (level + fromIntegral (hour + 1) * trend + seasonal) 0) season

meanAbsoluteError :: Series -> Series -> Double
meanAbsoluteError predicted actual = mean (U.zipWith (\p a -> abs (p - a)) predicted actual)

forecast :: Series -> Forecast
forecast actual =
  Forecast {chosen, lowestError = errors U.! chosen, hours = nextWeek (fit actual (candidates ! chosen))}
  where
    (known, heldBack) = U.splitAt training actual
    errors = U.convert (V.map (\candidate -> meanAbsoluteError (nextWeek (fit known candidate)) heldBack) candidates)
    -- The first of equals.
    chosen = U.minIndex errors

drawNormal :: State Rng Double
drawNormal = do
  radius <- (\u -> sqrt (-(2 * ln (1 - u)))) <$> float
  (\u -> radius * cos (2 * pi * u)) <$> float

drawHistory :: Screen -> State Rng Series
drawHistory screen = do
  growth <- (\u -> (u - 0.3) * 0.05) <$> float
  noise <- (\u -> 0.05 + u * 0.25) <$> float
  let impressions t = case hourly U.! (t `rem` week) of
        0 -> pure 0
        usual -> do
          normal <- drawNormal
          let drawn = fromIntegral usual * (1 + growth * fromIntegral t / fromIntegral week) * (1 + noise * normal)
          pure (max (floorDouble (drawn + 0.5)) 0)
  drawnHistory <- U.generateM history impressions
  hasOutage <- (== 0) <$> below 4
  if hasOutage
    then do
      hours <- (1 +) <$> below 24
      start <- below history
      pure (U.imap (\t y -> if t >= start && t < start + hours then 0 else y) drawnHistory)
    else pure drawnHistory
  where
    hourly = hourlyImpressions screen

hashForecast :: Hash -> Forecast -> Hash
hashForecast hash Forecast {chosen, lowestError, hours} =
  U.foldl' addFloat (hash `addInt` chosen `addFloat` lowestError) hours

iteration :: Series -> Word32 -> Word32
iteration histories seed = hashValue (foldl' hashForecast newHash (map (forecast . historyOf) picked))
  where
    first = evalState (below screens) (newRng seed)
    picked = [(first + n * 7) `rem` screens | n <- [0 .. perIteration - 1]]
    historyOf screen = U.slice (screen * history) history histories

main :: IO ()
main = do
  histories <- prepared (U.concat (map historyOf (V.toList (makePool screens 6))))
  run $ \i -> do
    everyone <- opaque histories
    pure (iteration everyone (fromIntegral i))
  where
    historyOf screen = evalState (drawHistory screen) (newRng (fromIntegral (10_000 + screen.id)))
