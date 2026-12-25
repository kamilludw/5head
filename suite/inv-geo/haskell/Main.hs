module Main (main) where

import Control.DeepSeq (NFData)
import Control.Monad (forM_, replicateM)
import Control.Monad.ST (runST)
import Control.Monad.State.Strict (State, evalState)
import Data.Vector (Vector, (!))
import Data.Vector qualified as V
import Data.Vector.Mutable qualified as VM
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable qualified as M
import Data.Word (Word32)
import GHC.Generics (Generic)
import Lib
import Lib.Math (cos, sin)
import Lib.Pool (Screen (..), makePool)
import Prelude hiding (cos, sin)

poolSize, searches, rows, columns :: Int
poolSize = 100_000
searches = 4000
rows = 600
columns = 800

minLat, minLon, cellDegrees, earthKm, radian :: Double
minLat = 36
minLon = -10
cellDegrees = 0.05
earthKm = 6371.0088
radian = 0.017453292519943295

-- | On the unit sphere.
data Position = Position {x :: Double, y :: Double, z :: Double}
  deriving stock (Generic)

data Point = Point
  { position :: Position,
    id :: Int,
    lat :: Double,
    lon :: Double,
    floorCents :: Int,
    impressions :: Int
  }
  deriving stock (Generic)

instance NFData Position

instance NFData Point

data Centre = Centre {position :: Position, row :: Int, column :: Int, cosLat :: Double}

data Search = Search {centre :: Centre, km :: Double, k :: Int}

data Hit = Hit {point :: Point, distance :: Double}

toPosition :: Double -> Double -> Position
toPosition lat lon =
  Position {x = cosLat * cos (lon * radian), y = cosLat * sin (lon * radian), z = sin (lat * radian)}
  where
    cosLat = cos (lat * radian)

-- | The squared chord; all distances here are, until they are shown.
distanceBetween :: Position -> Position -> Double
distanceBetween a b = dx * dx + dy * dy + dz * dz
  where
    dx = a.x - b.x
    dy = a.y - b.y
    dz = a.z - b.z

toPoint :: Screen -> Point
toPoint s =
  Point
    { position = toPosition s.lat s.lon,
      id = s.id,
      lat = s.lat,
      lon = s.lon,
      floorCents = s.floorCents,
      impressions = s.weeklyImpressions
    }

rowOf, columnOf :: Double -> Int
rowOf lat = floor ((lat - minLat) / cellDegrees)
columnOf lon = floor ((lon - minLon) / cellDegrees)

fromKm, toKm :: Double -> Double
fromKm km = chord * chord
  where
    chord = 2 * sin (km / (2 * earthKm))
toKm distance = 2 * earthKm * half * (1 + square * (1 / 6 + square * (3 / 40)))
  where
    half = sqrt distance / 2
    square = half * half

-- | The least distance of any point in this ring or a later one.
ringDistance :: Centre -> Int -> Double
ringDistance centre ring
  | ring < 2 = 0
  | otherwise = chord * chord
  where
    chord = centre.cosLat * sin (fromIntegral (ring - 1) * cellDegrees * radian)

-- | Cell @c@ holds the points from @starts ! c@ up to @starts ! (c + 1)@.
data Grid = Grid {starts :: U.Vector Int, points :: Vector Point}

makeGrid :: Vector Point -> Grid
makeGrid points = runST $ do
  starts <- M.replicate (rows * columns + 1) 0
  U.forM_ cells $ M.modify starts (+ 1)
  -- Counts become ends; filling from the back then turns the ends into starts.
  forM_ [1 .. rows * columns] $ \cell -> M.read starts (cell - 1) >>= \end -> M.modify starts (+ end) cell
  sorted <- V.thaw points
  forM_ [V.length points - 1, V.length points - 2 .. 0] $ \n -> do
    let cell = cells U.! n
    at <- subtract 1 <$> M.read starts cell
    M.write starts cell at
    VM.write sorted at $! points ! n
  Grid <$> U.freeze starts <*> V.freeze sorted
  where
    cells = U.generate (V.length points) (cellOf . (points !))
    cellOf point = rowOf point.lat * columns + columnOf point.lon

-- | Folds over the points in the cells that are @ring@ rows or columns away from the centre's.
foldRing :: (a -> Point -> a) -> Grid -> Centre -> Int -> a -> a
foldRing step grid centre ring initial = foldl' foldRow initial [max top 0 .. min bottom (rows - 1)]
  where
    top = centre.row - ring
    bottom = centre.row + ring
    left = centre.column - ring
    right = centre.column + ring
    foldRow total row
      | row == top || row == bottom = foldCells row (max left 0) (min right (columns - 1)) total
      | otherwise = foldCell row right (foldCell row left total)
    foldCell row column total
      | column >= 0 && column < columns = foldCells row column column total
      | otherwise = total
    foldCells row from to total = V.foldl' step total (V.slice start (end - start) grid.points)
      where
        start = grid.starts U.! (row * columns + from)
        end = grid.starts U.! (row * columns + to + 1)

-- | In the order visited.
within :: Grid -> Centre -> Double -> [Hit]
within grid centre km = reverse (foldl' (flip (foldRing collect grid centre)) [] rings)
  where
    limit = fromKm km
    rings = takeWhile (\ring -> ringDistance centre ring <= limit) [0 .. columns - 1]
    collect hits point
      | distance <= limit = Hit {point, distance} : hits
      | otherwise = hits
      where
        distance = distanceBetween centre.position point.position

-- | The nearest hits so far and their number, the farthest first.
data Nearest = Nearest {size :: Int, hits :: [Hit]}

-- | The nearest first.
nearest :: Grid -> Centre -> Int -> [Hit]
nearest grid centre k = reverse (search 0 Nearest {size = 0, hits = []}).hits
  where
    search ring found
      | ring == columns || ringDistance centre ring > limit found = found
      | otherwise = search (ring + 1) (foldRing collect grid centre ring found)
    collect found point
      | distance <= limit found = insert Hit {point, distance} found
      | otherwise = found
      where
        distance = distanceBetween centre.position point.position
    -- How near a point must be to become one of the k nearest.
    limit found = case found.hits of
      farthest : _ | found.size == k -> farthest.distance
      _ -> 1 / 0
    insert hit found
      | found.size == k = Nearest {size = k, hits = drop 1 (insertHit hit found.hits)}
      | otherwise = Nearest {size = found.size + 1, hits = insertHit hit found.hits}

-- | Keeps the farthest first.
insertHit :: Hit -> [Hit] -> [Hit]
insertHit hit (farthest : rest)
  | hit `isNearer` farthest = let !nearer = insertHit hit rest in farthest : nearer
insertHit hit hits = hit : hits

isNearer :: Hit -> Hit -> Bool
isNearer a b = a.distance < b.distance || (a.distance == b.distance && a.point.id < b.point.id)

drawCentre :: Vector Point -> State Rng Centre
drawCentre points = do
  remote <- (== 0) <$> below 8
  if remote
    then do
      lat <- (\u -> minLat + u * 30) <$> float
      lon <- (\u -> minLon + u * 40) <$> float
      pure (centreAt lat lon)
    else do
      near <- (points !) <$> below poolSize
      lat <- (\u -> near.lat + (u - 0.5) * 0.1) <$> float
      lon <- (\u -> near.lon + (u - 0.5) * 0.1) <$> float
      pure (centreAt lat lon)
  where
    centreAt lat lon =
      Centre {position = toPosition lat lon, row = rowOf lat, column = columnOf lon, cosLat = cos (lat * radian)}

drawSearch :: Vector Point -> State Rng Search
drawSearch points = do
  centre <- drawCentre points
  km <- (\u -> 0.5 + u * 4.5) <$> float
  k <- (5 +) <$> below 16
  pure Search {centre, km, k}

answer :: Grid -> Hash -> Search -> Hash
answer grid hash Search {centre, km, k} = foldl' addHit summed (nearest grid centre k)
  where
    around = within grid centre km
    summed =
      hash
        `addInt` length around
        `addInt` sum (map (.point.impressions) around)
        `addFloat` sum (map (toKm . (.distance)) around)
    addHit h hit = h `addInt` hit.point.id `addFloat` toKm hit.distance

iteration :: Vector Point -> Word32 -> Word32
iteration points seed = hashValue (foldl' (answer grid) newHash drawn)
  where
    (maxFloor, drawn) = flip evalState (newRng seed) $ do
      highest <- (800 +) <$> below 1200
      (highest,) <$> replicateM searches (drawSearch points)
    grid = makeGrid (V.filter (\point -> point.floorCents <= maxFloor) points)

main :: IO ()
main = do
  points <- prepared (V.map toPoint (makePool poolSize 3))
  run $ \i -> do
    everywhere <- opaque points
    pure (iteration everywhere (fromIntegral i))
