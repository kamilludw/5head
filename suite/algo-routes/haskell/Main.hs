module Main (main) where

import Control.DeepSeq (NFData)
import Control.Monad (foldM, forM, when)
import Control.Monad.ST (ST, runST)
import Control.Monad.State.Strict (State, evalState)
import Data.Containers.ListUtils (nubOrd)
import Data.HashMap.Strict qualified as HashMap
import Data.Vector qualified as Lazy
import Data.Vector.Strict (Vector, (!))
import Data.Vector.Strict qualified as V
import Data.Vector.Strict.Mutable qualified as Boxed
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable (STVector)
import Data.Vector.Unboxed.Mutable qualified as M
import GHC.Generics (Generic)
import Lib
import Lib.Math (cos)
import Lib.Pool (Screen (..), makePool)
import Prelude hiding (cos)

tours, stopCount, minScreens, moveLimit, longestRun :: Int
tours = 8
stopCount = 250
minScreens = 300
moveLimit = 120
longestRun = 3

-- | A screen and its place in metres from the first screen of its city.
data Stop = Stop {id :: Int, x :: Int, y :: Int}
  deriving stock (Generic)

instance NFData Stop

toStops :: [Screen] -> Vector Stop
toStops [] = V.empty
toStops screens@(first : _) = V.fromList (map toStop screens)
  where
    toStop s =
      Stop
        { id = s.id,
          x = floor ((s.lon - first.lon) * metresPerDegree * cosLat + 0.5),
          y = floor ((s.lat - first.lat) * metresPerDegree + 0.5)
        }
    cosLat = cos (first.lat * 0.017453292519943295)
    metresPerDegree = 111_320

makeCities :: Vector (Vector Stop)
makeCities = V.fromList (map toStops (filter ((>= minScreens) . length) (map inCity (nubOrd (map (.city) pool)))))
  where
    pool = Lazy.toList (makePool 20_000 3)
    inCity city = reverse (HashMap.findWithDefault [] city byCity)
    byCity = HashMap.fromListWith (++) [(s.city, [s]) | s <- pool]

drawStops :: Vector Stop -> State Rng (Vector Stop)
drawStops city = do
  swaps <- forM [0 .. stopCount - 1] $ \n -> (\other -> (n, n + other)) <$> below (V.length city - n)
  pure $! V.take stopCount (V.modify (\stops -> mapM_ (uncurry (Boxed.swap stops)) swaps) city)

-- | In metres, between all pairs of stops.
data Distances = Distances {size :: Int, metres :: U.Vector Int}

measure :: Vector Stop -> Distances
measure stops = Distances {size, metres = U.generate (size * size) metresAt}
  where
    size = V.length stops
    metresAt n = apart (stops ! (n `quot` size)) (stops ! (n `rem` size))
    apart from to = floor (sqrt (dx * dx + dy * dy) + 0.5 :: Double)
      where
        dx = fromIntegral (from.x - to.x)
        dy = fromIntegral (from.y - to.y)

between :: Distances -> Int -> Int -> Int
between distances a b = distances.metres U.! (a * distances.size + b)

-- | From stop 0; of equals the lowest stop.
nearestNeighbour :: Distances -> [Int]
nearestNeighbour distances = go 0 (U.enumFromN 1 (distances.size - 1))
  where
    go at left
      | U.null left = [at]
      | otherwise = let nearest = U.minimumOn (between distances at) left in at : go nearest (U.filter (/= nearest) left)

-- | A closed tour, improved step by step: stops by position. The first one never moves.
data Tour s = Tour {order :: STVector s Int, distances :: Distances}

-- | The stop at a position; the last is followed by the first.
stopAt :: Tour s -> Int -> ST s Int
stopAt tour position = M.read tour.order (if position == M.length tour.order then 0 else position)

tourLength :: Tour s -> ST s Int
tourLength tour = foldM addLeg 0 [0 .. M.length tour.order - 1]
  where
    addLeg total i = do
      leg <- between tour.distances <$> stopAt tour i <*> stopAt tour (i + 1)
      pure $! total + leg

-- | Moves made so far.
data Moves = Moves {twoOpts :: Int, orOpts :: Int}
  deriving stock (Eq)

isAtLimit :: Moves -> Bool
isAtLimit moves = moves.twoOpts + moves.orOpts == moveLimit

improve :: Tour s -> Moves -> ST s Moves
improve tour before = do
  after <- twoOpt tour before >>= orOpt tour
  if after == before || isAtLimit after then pure after else improve tour after

twoOpt :: Tour s -> Moves -> ST s Moves
twoOpt tour = go 0 2
  where
    size = M.length tour.order
    distance = between tour.distances
    go i j moves
      | i == size || isAtLimit moves = pure moves
      | j >= size = go (i + 1) (i + 3) moves
      | otherwise = do
          a <- stopAt tour i
          b <- stopAt tour (i + 1)
          c <- stopAt tour j
          d <- stopAt tour (j + 1)
          if distance a c + distance b d >= distance a b + distance c d
            then go i (j + 1) moves
            else do
              turn tour (i + 1) (j + 1)
              go i (j + 1) moves {twoOpts = moves.twoOpts + 1}

-- | Reverses the stops from @start@ up to, not including, @end@.
turn :: Tour s -> Int -> Int -> ST s ()
turn tour start end = when (start < end - 1) $ do
  M.swap tour.order start (end - 1)
  turn tour (start + 1) (end - 1)

orOpt :: Tour s -> Moves -> ST s Moves
orOpt tour = go 1 1
  where
    go run' start moves
      | run' > longestRun || isAtLimit moves = pure moves
      | start + run' > M.length tour.order = go (run' + 1) 1 moves
      | otherwise = do
          isMoved <- moveRun tour start run'
          go run' (start + 1) (if isMoved then moves {orOpts = moves.orOpts + 1} else moves)

-- | A leg, by the position where it starts, and whether the run goes there the other way round.
data Target = Target {position :: Int, isTurned :: Bool}

-- | Moves the run to where it adds least to the tour, if that is a gain.
moveRun :: Tour s -> Int -> Int -> ST s Bool
moveRun tour start size = do
  before <- stopAt tour (start - 1)
  first <- stopAt tour start
  last' <- stopAt tour (end - 1)
  after <- stopAt tour end
  let find i least best
        | i == M.length tour.order = pure best
        | i == start - 1 = find end least best
        | otherwise = do
            from <- stopAt tour i
            to <- stopAt tour (i + 1)
            let leg = distance from to
                added = distance from first + distance last' to - leg
                addedTurned = distance from last' + distance first to - leg
            if addedTurned < min least added
              then find (i + 1) addedTurned (Just Target {position = i, isTurned = True})
              else
                if added < least
                  then find (i + 1) added (Just Target {position = i, isTurned = False})
                  else find (i + 1) least best
  target <- find 0 (distance before first + distance last' after - distance before after) Nothing
  maybe (pure False) (\to -> True <$ move to) target
  where
    end = start + size
    distance = between tour.distances
    -- Turning the run and what it passes over swaps the two, but leaves both backwards.
    move Target {position, isTurned}
      | position < start = do
          let landing = position + 1
          turn tour landing end
          turn tour (landing + size) end
          when (not isTurned) $ turn tour landing (landing + size)
      | otherwise = do
          let landing = position + 1 - size
          turn tour start (position + 1)
          turn tour start landing
          when (not isTurned) $ turn tour landing (position + 1)

hashTour :: Hash -> Vector Stop -> Hash
hashTour hash stops = runST $ do
  let distances = measure stops
  order <- U.thaw (U.fromList (nearestNeighbour distances))
  let tour = Tour {order, distances}
  before <- tourLength tour
  moves <- improve tour Moves {twoOpts = 0, orOpts = 0}
  after <- tourLength tour
  let measured = foldl' addInt hash [before, moves.twoOpts, moves.orOpts, after]
  M.foldl' (\h stop -> addInt h (stops ! stop).id) measured order

main :: IO ()
main = do
  cities <- prepared makeCities
  run $ \i -> do
    known <- opaque cities
    let next hash _ = do
          stops <- below (V.length known) >>= drawStops . (known !)
          pure $! hashTour hash stops
    pure (hashValue (evalState (foldM next newHash [1 .. tours]) (newRng (fromIntegral i))))
