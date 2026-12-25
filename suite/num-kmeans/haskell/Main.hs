module Main (main) where

import Control.Monad (forM_, replicateM)
import Control.Monad.State.Strict (State, evalState)
import Data.Vector.Unboxed (Vector, (!))
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable qualified as M
import Data.Word (Word32)
import Lib

dimensions, pointCount, centreCount, clusterCount, steps :: Int
dimensions = 8
pointCount = 60_000
centreCount = 24
clusterCount = 16
steps = 10

-- | The coordinates of point after point. Centroids are stored in the same way.
type Points = Vector Double

coordinates :: Points -> Int -> Vector Double
coordinates points p = U.slice (p * dimensions) dimensions points

makePoints :: State Rng Points
makePoints = do
  centres <- U.replicateM (centreCount * dimensions) ((* 10) <$> float)
  U.concat <$> replicateM pointCount (below centreCount >>= U.mapM addNoise . coordinates centres)
  where
    addNoise x = (\a b c -> x + (a + b + c - 1.5) * 2) <$> float <*> float <*> float

chooseStart :: Points -> State Rng Points
chooseStart points = U.concat . map (coordinates points) . reverse <$> choose []
  where
    choose chosen
      | length chosen == clusterCount = pure chosen
      | otherwise = do
          p <- below pointCount
          choose (if p `elem` chosen then chosen else p : chosen)

squaredDistance :: Vector Double -> Vector Double -> Double
squaredDistance a b = U.sum (U.zipWith (\x y -> (x - y) * (x - y)) a b)

-- | The least squared distance to a centroid, and the cluster of that centroid.
nearest :: Points -> Points -> Int -> (Double, Int)
nearest points centroids p = go 0 (1 / 0) 0
  where
    point = coordinates points p
    go !c !least !cluster
      | c == clusterCount = (least, cluster)
      | distance < least = go (c + 1) distance c
      | otherwise = go (c + 1) least cluster
      where
        distance = squaredDistance point (coordinates centroids c)

countPoints :: Vector Int -> Vector Int
countPoints clusters = U.accumulate (+) (U.replicate clusterCount 0) (U.map (,1) clusters)

moveCentroids :: Points -> Vector Int -> Vector Int -> Points -> Points
moveCentroids points clusters counts = U.imap move
  where
    move i old
      | count > 0 = sums ! i / fromIntegral count
      | otherwise = old
      where
        count = counts ! (i `quot` dimensions)
    sums = U.create $ do
      totals <- M.replicate (clusterCount * dimensions) 0
      forM_ [0 .. pointCount - 1] $ \p ->
        forM_ [0 .. dimensions - 1] $ \d ->
          M.modify totals (+ points ! (p * dimensions + d)) (clusters ! p * dimensions + d)
      pure totals

data Clustering = Clustering {centroids :: Points, clusters :: Vector Int, counts :: Vector Int, hash :: Hash}

step :: Points -> Clustering -> Clustering
step points Clustering {centroids, clusters, hash} =
  Clustering
    { centroids = moveCentroids points assigned counts centroids,
      clusters = assigned,
      counts,
      hash = hash `addFloat` U.sum distances `addInt` changes
    }
  where
    (distances, assigned) = U.unzip (U.generate pointCount (nearest points centroids))
    changes = U.length (U.filter id (U.zipWith (/=) clusters assigned))
    counts = countPoints assigned

iteration :: Points -> Word32 -> Word32
iteration points seed = hashValue (U.foldl' addInt (U.foldl' addInt (U.foldl' addFloat final.hash final.centroids) final.counts) final.clusters)
  where
    start =
      Clustering
        { centroids = evalState (chooseStart points) (newRng seed),
          clusters = U.replicate pointCount 0,
          counts = U.empty,
          hash = newHash
        }
    final = iterate (step points) start !! steps

main :: IO ()
main = do
  points <- prepared (evalState makePoints (newRng 1))
  run $ \i -> do
    known <- opaque points
    pure (iteration known (fromIntegral i))
