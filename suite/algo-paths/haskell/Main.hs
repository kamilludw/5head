module Main (main) where

import Control.DeepSeq (NFData)
import Control.Monad (foldM, forM_, replicateM)
import Control.Monad.ST (ST)
import Control.Monad.State.Strict (State, evalState)
import Data.Vector.Unboxed (Vector, (!))
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable (STVector)
import Data.Vector.Unboxed.Mutable qualified as M
import GHC.Generics (Generic)
import Lib

side, junctions, spacing, mainEvery, mainPace, unreached :: Int
side = 200
junctions = side * side
spacing = 250
mainEvery = 20
mainPace = 2
unreached = 2_147_483_647

depots, destinations, pairs :: Int
depots = 3
destinations = 50
pairs = 24

-- | The roads that leave junction @n@ are @firstRoad ! n@ up to, not including, @firstRoad ! (n + 1)@.
data Network = Network
  { -- | In metres.
    positions :: Vector (Int, Int),
    firstRoad :: Vector Int,
    ends :: Vector Int,
    costs :: Vector Int
  }
  deriving stock (Generic)

instance NFData Network

data Road = Road {from :: Int, to :: Int, cost :: Int}

distance :: (Int, Int) -> (Int, Int) -> Double
distance (x1, y1) (x2, y2) = sqrt (dx * dx + dy * dy)
  where
    dx = fromIntegral x1 - fromIntegral x2
    dy = fromIntegral y1 - fromIntegral y2

drawRoads :: Vector (Int, Int) -> State Rng [Road]
drawRoads positions = concat <$> sequence [roadsAt row column | row <- [0 .. side - 1], column <- [0 .. side - 1]]
  where
    roadsAt row column = do
      right <- if hasRight then connect node (node + 1) 3 (row `rem` mainEvery == 0) else pure []
      lower <- if hasLower then connect node (node + side) 3 (column `rem` mainEvery == 0) else pure []
      diagonal <- if hasRight && hasLower then connect node (node + side + 1) 17 False else pure []
      pure (right ++ lower ++ diagonal)
      where
        node = row * side + column
        hasRight = column + 1 < side
        hasLower = row + 1 < side

    connect :: Int -> Int -> Int -> Bool -> State Rng [Road]
    connect a b _ True = pure (bothWays a b mainPace)
    connect a b missing False = do
      fate <- below 20
      if fate < missing
        then pure []
        else do
          pace <- (3 +) <$> below 4
          pure $ case (fate, bothWays a b pace) of
            (18, [away, _]) -> [away]
            (19, [_, towards]) -> [towards]
            (_, both) -> both

    bothWays a b pace = [Road {from = a, to = b, cost}, Road {from = b, to = a, cost}]
      where
        cost = ceiling (distance (positions ! a) (positions ! b)) * pace

makeNetwork :: Network
makeNetwork = Network {positions, firstRoad, ends, costs}
  where
    (positions, roads) = flip evalState (newRng 1) $ do
      drawn <- U.generateM junctions $ \node -> do
        x <- (spacing * (node `rem` side) +) <$> below 151
        y <- (spacing * (node `quot` side) +) <$> below 151
        pure (x, y)
      (drawn,) <$> drawRoads drawn
    firstRoad = U.scanl' (+) 0 (U.accum (+) (U.replicate junctions 0) [(road.from, 1) | road <- roads])
    (ends, costs) = U.unzip $ U.create $ do
      next <- U.thaw firstRoad
      sorted <- M.new (length roads)
      forM_ roads $ \road -> do
        slot <- M.read next road.from
        M.write next road.from (slot + 1)
        M.write sorted slot (road.to, road.cost)
      pure sorted

-- | A priority and a node.
type Entry = (Int, Int)

isBefore :: Entry -> Entry -> Bool
isBefore (priority1, node1) (priority2, node2) = priority1 < priority2 || priority1 == priority2 && node1 < node2

-- | A binary heap with the lowest entry on top, in the first places of a buffer that grows.
data Queue s = Queue {entries :: STVector s Entry, size :: Int}

singleton :: Entry -> ST s (Queue s)
singleton entry = do
  entries <- M.replicate 4 entry
  pure Queue {entries, size = 1}

push :: Queue s -> Entry -> ST s (Queue s)
push Queue {entries, size} entry = do
  roomy <- if size < M.length entries then pure entries else M.grow entries size
  rise roomy size
  pure Queue {entries = roomy, size = size + 1}
  where
    rise items 0 = M.write items 0 entry
    rise items i = do
      let parent = (i - 1) `quot` 2
      above <- M.read items parent
      if entry `isBefore` above
        then M.write items i above >> rise items parent
        else M.write items i entry

pop :: Queue s -> ST s (Maybe (Entry, Queue s))
pop Queue {entries, size}
  | size == 0 = pure Nothing
  | otherwise = do
      top <- M.read entries 0
      M.read entries left >>= sink 0
      pure (Just (top, Queue {entries, size = left}))
  where
    left = size - 1
    sink i entry
      | child >= left = M.write entries i entry
      | otherwise = do
          one <- M.read entries child
          other <- if child + 1 < left then M.read entries (child + 1) else pure one
          let (lower, next) = if other `isBefore` one then (child + 1, other) else (child, one)
          if next `isBefore` entry
            then M.write entries i next >> sink lower entry
            else M.write entries i entry
      where
        child = 2 * i + 1

-- | The cheapest ways known from one junction to the others.
data Ways s = Ways {costs :: STVector s Int, previous :: STVector s Int}

data Tree = Tree {source :: Int, costs :: Vector Int, previous :: Vector Int}

startFrom :: Int -> ST s (Ways s)
startFrom source = do
  costs <- M.replicate junctions unreached
  M.write costs source 0
  previous <- M.replicate junctions 0
  pure Ways {costs, previous}

-- | Follows the roads from a junction that can be reached at this cost. Queues the ends for which that is a better way,
-- with the bound added to their cost.
relax :: Network -> (Int -> Int) -> Ways s -> Queue s -> Int -> Int -> ST s (Queue s)
relax network bound ways start node cost = foldM follow start [first .. end - 1]
  where
    first = network.firstRoad ! node
    end = network.firstRoad ! (node + 1)
    follow queue road = do
      let next = network.ends ! road
          through = cost + network.costs ! road
      known <- M.read ways.costs next
      if through >= known
        then pure queue
        else do
          M.write ways.costs next through
          M.write ways.previous next node
          push queue (through + bound next, next)

dijkstra :: Network -> Int -> Tree
dijkstra network source = Tree {source, costs, previous}
  where
    (costs, previous) = U.unzip $ U.create $ do
      ways <- startFrom source
      singleton (0, source) >>= go ways
      pure (M.zip ways.costs ways.previous)
    go :: Ways s -> Queue s -> ST s ()
    go ways start =
      pop start >>= \case
        Nothing -> pure ()
        Just ((cost, node), queue) -> do
          known <- M.read ways.costs node
          if cost > known then go ways queue else relax network (const 0) ways queue node cost >>= go ways

-- | Stops at the target. Also returns the number of junctions settled.
aStar :: Network -> Int -> Int -> (Int, Tree)
aStar network source target = (settled, Tree {source, costs, previous})
  where
    (costs, previous) = U.unzip found
    (settled, found) = U.createT $ do
      ways <- startFrom source
      isSettled <- M.replicate junctions False
      count <- singleton (bound source, source) >>= go ways isSettled 0
      pure (count, M.zip ways.costs ways.previous)

    go :: Ways s -> STVector s Bool -> Int -> Queue s -> ST s Int
    go ways isSettled !count start =
      pop start >>= \case
        Nothing -> pure count
        Just ((_, node), queue) -> do
          isDone <- M.read isSettled node
          if isDone
            then go ways isSettled count queue
            else do
              M.write isSettled node True
              if node == target
                then pure (count + 1)
                else do
                  cost <- M.read ways.costs node
                  relax network bound ways queue node cost >>= go ways isSettled (count + 1)

    goal = network.positions ! target
    bound node = mainPace * floor (distance (network.positions ! node) goal)

-- | From the source to the target, both included; empty if there is no way.
pathTo :: Tree -> Int -> [Int]
pathTo tree target
  | tree.costs ! target == unreached = []
  | otherwise = go target []
  where
    go node path
      | node == tree.source = node : path
      | otherwise = go (tree.previous ! node) (node : path)

hashPath :: Hash -> [Int] -> Hash
hashPath hash path = foldl' addInt (addInt hash (length path)) path

hashDepot :: Network -> Hash -> State Rng Hash
hashDepot network hash = do
  tree <- dijkstra network <$> below junctions
  targets <- replicateM destinations (below junctions)
  pure $! foldl' hashPath (U.foldl' addInt hash tree.costs) (map (pathTo tree) targets)

hashPair :: Network -> Hash -> State Rng Hash
hashPair network hash = do
  source <- below junctions
  target <- below junctions
  let (settled, tree) = aStar network source target
  pure $! hashPath (hash `addInt` (tree.costs ! target) `addInt` settled) (pathTo tree target)

main :: IO ()
main = do
  network <- prepared makeNetwork
  run $ \i -> do
    roads <- opaque network
    let steps = replicate depots (hashDepot roads) ++ replicate pairs (hashPair roads)
    pure (hashValue (evalState (foldM (\hash step -> step hash) newHash steps) (newRng (fromIntegral i))))
