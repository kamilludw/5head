module Main (main) where

import Control.Concurrent.Async (forConcurrently_)
import Control.Monad (foldM, foldM_, forM_, replicateM)
import Control.Monad.State.Strict (State, evalState)
import Data.Vector.Unboxed (Vector)
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable (IOVector)
import Data.Vector.Unboxed.Mutable qualified as M
import Lib

width, height, steps, threads :: Int
width = 1_280
height = 1_024
steps = 40
threads = 4

-- | A rectangle that starts out hotter than the rest.
data Plate = Plate {left :: Int, top :: Int, width :: Int, height :: Int, temperature :: Double}

drawPlate :: State Rng Plate
drawPlate = do
  left <- below (width - 80)
  top <- below (height - 80)
  plateWidth <- (20 +) <$> below 60
  plateHeight <- (20 +) <$> below 60
  temperature <- (\u -> 40 + 50 * u) <$> float
  pure Plate {left, top, width = plateWidth, height = plateHeight, temperature}

-- | The cells row by row.
type Grid = IOVector Double

-- | Runs the work on 4 threads, each with the first and the end of a quarter of the rows, and waits for all of them.
inBands :: (Int -> Int -> IO ()) -> IO ()
inBands work = forConcurrently_ [0 .. threads - 1] $ \t ->
  work (t * height `quot` threads) ((t + 1) * height `quot` threads)

start :: Grid -> [Plate] -> Int -> Int -> IO ()
start grid plates firstRow endRow = do
  M.set (M.slice (firstRow * width) ((endRow - firstRow) * width) grid) 20
  forM_ plates $ \plate ->
    forM_ [max plate.top firstRow .. min (plate.top + plate.height) endRow - 1] $ \y ->
      M.set (M.slice (y * width + plate.left) plate.width grid) plate.temperature

step :: Vector Double -> Grid -> Grid -> Int -> Int -> IO ()
step conductivity from to firstRow endRow = forM_ [firstRow .. endRow - 1] $ \y -> do
  let row = y * width
  if y == 0 || y == height - 1
    then M.copy (M.slice row width to) (M.slice row width from)
    else do
      M.read from row >>= M.write to row
      M.read from (row + width - 1) >>= M.write to (row + width - 1)
      forM_ [row + 1 .. row + width - 2] $ \cell -> do
        heat <- M.read from cell
        above <- M.read from (cell - width)
        below' <- M.read from (cell + width)
        before <- M.read from (cell - 1)
        after <- M.read from (cell + 1)
        let neighbours = above + below' + before + after
        M.write to cell (heat + conductivity U.! cell * (neighbours - 4 * heat))

sumRows :: Grid -> IOVector Double -> Int -> Int -> IO ()
sumRows grid sums firstRow endRow = forM_ [firstRow .. endRow - 1] $ \y ->
  M.foldl' (+) 0 (M.slice (y * width) width grid) >>= M.write sums y

main :: IO ()
main = do
  conductivity <- prepared (evalState (U.replicateM (width * height) ((\u -> 0.05 + 0.2 * u) <$> float)) (newRng 1))
  one <- M.new (width * height)
  other <- M.new (width * height)
  rowSums <- M.new height
  run $ \i -> do
    let plates = evalState (replicateM 64 drawPlate) (newRng (fromIntegral i))
    inBands (start one plates)
    foldM_ (\(from, to) _ -> (to, from) <$ inBands (step conductivity from to)) (one, other) [1 .. steps]
    -- After an even number of steps the last result is where the first grid was.
    inBands (sumRows one rowSums)
    summed <- foldM (\hash y -> addFloat hash <$> M.read rowSums y) newHash [0 .. height - 1]
    hashValue <$> foldM (\hash cell -> addFloat hash <$> M.read one cell) summed [0, 101 .. width * height - 1]
