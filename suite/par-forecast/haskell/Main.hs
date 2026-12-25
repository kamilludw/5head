module Main (main) where

import Control.Concurrent.Async (forConcurrently_)
import Control.Monad (forM_)
import Control.Monad.ST (runST)
import Control.Monad.State.Strict (State, evalState)
import Data.Foldable (toList)
import Data.Int (Int32)
import Data.Vector.Strict qualified as V
import Data.Vector.Unboxed (Vector, (!))
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable (IOVector)
import Data.Vector.Unboxed.Mutable qualified as M
import Lib
import Lib.Pool

screenCount, historyDays, windowDays, forecastDays, threads :: Int
screenCount = 20_000
historyDays = 168
windowDays = 112
forecastDays = 14
threads = 4

trendSmoothing :: Double
trendSmoothing = 0.02

weekdays :: Vector Int
weekdays = U.fromList [95, 100, 100, 105, 120, 110, 70]

data Smoothing = Smoothing {alpha :: Double, gamma :: Double}

smoothings :: V.Vector Smoothing
smoothings = V.fromList [Smoothing {alpha, gamma} | alpha <- [0.1, 0.3, 0.5], gamma <- [0.1, 0.3]]

data Model = Model {level :: Double, trend :: Double, season :: Vector Double, days :: Int}

mean :: Vector Int32 -> Double
mean values = U.sum (U.map fromIntegral values) / fromIntegral (U.length values)

fit :: Vector Int32 -> Smoothing -> Model
fit values Smoothing {alpha, gamma} = runST $ do
  season <- U.thaw (U.map (subtract firstLevel . fromIntegral) (U.take 7 values))
  let go !day !level !trend
        | day == days = (\final -> Model {level, trend, season = final, days}) <$> U.freeze season
        | otherwise = do
            seasonal <- M.read season (day `rem` 7)
            let value = fromIntegral (values ! day)
                next = alpha * (value - seasonal) + (1 - alpha) * (level + trend)
            M.write season (day `rem` 7) (gamma * (value - next) + (1 - gamma) * seasonal)
            go (day + 1) next (trendSmoothing * (next - level) + (1 - trendSmoothing) * trend)
  go 7 firstLevel ((mean (U.slice 7 7 values) - firstLevel) / 7)
  where
    days = U.length values
    firstLevel = mean (U.take 7 values)

-- | The second argument is 0 for the first day after the ones the model was fitted to.
predict :: Model -> Int -> Double
predict model ahead = model.level + fromIntegral (ahead + 1) * model.trend + model.season ! ((model.days + ahead) `rem` 7)

testError :: Vector Int32 -> Smoothing -> Double
testError window smoothing = U.sum (U.imap (\ahead value -> abs (fromIntegral value - predict model ahead)) test)
  where
    (past, test) = U.splitAt (windowDays - forecastDays) window
    model = fit past smoothing

-- | The place of the smoothing pair with the lowest error, the first one on a tie.
findWinner :: Vector Int32 -> Int
findWinner window = U.minIndex (V.convert (V.map (testError window) smoothings))

data Results = Results {forecasts :: IOVector Int32, winners :: IOVector Int}

forecastScreen :: Vector Int32 -> Int -> Results -> Int -> IO ()
forecastScreen history startDay results screen = do
  M.write results.winners screen winner
  forM_ [0 .. forecastDays - 1] $ \ahead ->
    M.write results.forecasts (screen * forecastDays + ahead) (max 0 (floor (predict model ahead + 0.5)))
  where
    window = U.slice (screen * historyDays + startDay) windowDays history
    winner = findWinner window
    model = fit window (smoothings V.! winner)

-- | The days of screen after screen.
makeHistory :: Vector Int32
makeHistory = U.concat (map screenHistory (toList (makePool screenCount 1)))

screenHistory :: Screen -> Vector Int32
screenHistory screen = evalState draw (newRng (fromIntegral screen.id))
  where
    draw :: State Rng (Vector Int32)
    draw = do
      growth <- subtract 2 <$> below 5
      U.generateM historyDays $ \day -> do
        noise <- (80 +) <$> below 41
        pure (fromIntegral (screen.weeklyImpressions * weekdays ! (day `rem` 7) * (1000 + growth * day) * noise `quot` 70_000_000))

main :: IO ()
main = do
  history <- prepared makeHistory
  results <- Results <$> M.new (screenCount * forecastDays) <*> M.new screenCount
  run $ \i -> do
    known <- opaque history
    let share = screenCount `quot` threads
        startDay = i `rem` (historyDays - windowDays)
    forConcurrently_ [0 .. threads - 1] $ \t ->
      forM_ [t * share .. (t + 1) * share - 1] (forecastScreen known startDay results)
    forecasted <- M.foldl' (\hash value -> addInt hash (fromIntegral value)) newHash results.forecasts
    hashValue <$> M.foldl' addInt forecasted results.winners
