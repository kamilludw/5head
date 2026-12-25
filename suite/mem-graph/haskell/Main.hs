module Main (main) where

import Control.Monad (foldM, forM_, replicateM_, unless)
import Control.Monad.State.Strict (StateT, evalStateT, lift)
import Data.IORef (IORef, modifyIORef', newIORef, readIORef, writeIORef)
import Data.Maybe (fromMaybe)
import Data.Ord (Down (..), comparing)
import Data.Vector.Strict.Mutable (IOVector)
import Data.Vector.Strict.Mutable qualified as M
import Data.Vector.Unboxed (Vector, (!))
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable qualified as UM
import Lib

nodeCount, rewires, replacements, searches, searchLimit, walkSteps :: Int
nodeCount = 300_000
rewires = 40_000
replacements = 4000
searches = 60
searchLimit = 1500
walkSteps = 50_000

data Node = Node
  { id :: Int,
    score :: Int,
    -- | Places in the graph's nodes.
    neighbours :: Vector Int,
    -- | The number of the last search that reached this node.
    seenBy :: Int
  }

data Graph = Graph {nodes :: IOVector Node, links :: IORef Int, nextId :: IORef Int, searchNumber :: IORef Int}

-- | What draws random numbers while it changes the graph.
type Drawing = StateT Rng IO

makeGraph :: Drawing Graph
makeGraph = do
  graph <- lift $ do
    nodes <- M.replicate nodeCount Node {id = 0, score = 0, neighbours = U.empty, seenBy = 0}
    Graph nodes <$> newIORef 0 <*> newIORef 0 <*> newIORef 0
  forM_ [0 .. nodeCount - 1] (createNode graph)
  forM_ [0 .. nodeCount - 1] $ \place -> linkRandomly graph place 4
  pure graph

-- | Puts a new node in the place.
createNode :: Graph -> Int -> Drawing ()
createNode graph place = do
  score <- below 1000
  lift $ do
    number <- readIORef graph.nextId
    writeIORef graph.nextId $! number + 1
    M.write graph.nodes place Node {id = number, score, neighbours = U.empty, seenBy = 0}

randomPlace :: Drawing Int
randomPlace = below nodeCount

randomNeighbour :: Graph -> Int -> Drawing (Maybe Int)
randomNeighbour graph place = do
  node <- lift (M.read graph.nodes place)
  if U.null node.neighbours
    then pure Nothing
    else Just . (node.neighbours !) <$> below (U.length node.neighbours)

linkRandomly :: Graph -> Int -> Int -> Drawing ()
linkRandomly graph place times = replicateM_ times (randomPlace >>= lift . link graph place)

changeNeighbours :: Graph -> (Vector Int -> Vector Int) -> Int -> IO ()
changeNeighbours graph change = M.modify graph.nodes (\node -> node {neighbours = change node.neighbours})

link :: Graph -> Int -> Int -> IO ()
link graph a b = do
  node <- M.read graph.nodes a
  unless (a == b || U.elem b node.neighbours) $ do
    changeNeighbours graph (`U.snoc` b) a
    changeNeighbours graph (`U.snoc` a) b
    modifyIORef' graph.links (+ 1)

unlink :: Graph -> Int -> Int -> IO ()
unlink graph a b = do
  changeNeighbours graph (without b) a
  changeNeighbours graph (without a) b
  modifyIORef' graph.links (subtract 1)

-- | The last neighbour moves into the gap.
without :: Int -> Vector Int -> Vector Int
without neighbour neighbours = U.init (neighbours U.// [(at, U.last neighbours)])
  where
    at = fromMaybe (error "links go both ways") (U.elemIndex neighbour neighbours)

rewire :: Graph -> Drawing ()
rewire graph = do
  place <- randomPlace
  neighbour <- randomNeighbour graph place
  forM_ neighbour $ \old -> do
    target <- randomPlace
    lift $ do
      unlink graph place old
      link graph place target

replace :: Graph -> Int -> Drawing ()
replace graph place = do
  old <- lift (M.read graph.nodes place)
  createNode graph place
  lift $ do
    U.forM_ old.neighbours (changeNeighbours graph (without place))
    modifyIORef' graph.links (subtract (U.length old.neighbours))
  linkRandomly graph place 8

-- | Breadth first; stops at the limit.
search :: Graph -> Int -> IO (Vector Int)
search graph start = do
  number <- (+ 1) <$> readIORef graph.searchNumber
  writeIORef graph.searchNumber $! number
  found <- UM.new searchLimit
  let visit count place
        | count == searchLimit = pure count
        | otherwise = do
            node <- M.read graph.nodes place
            if node.seenBy == number
              then pure count
              else do
                M.write graph.nodes place node {seenBy = number}
                UM.write found count place
                pure (count + 1)
      expand !next !count
        | next == count || count == searchLimit = pure count
        | otherwise = do
            node <- UM.read found next >>= M.read graph.nodes
            U.foldM' visit count node.neighbours >>= expand (next + 1)
  count <- visit 0 start >>= expand 0
  U.freeze (UM.take count found)

-- | The total score of the neighbours and the id of the node for which it is highest.
findHub :: Graph -> Vector Int -> IO (Int, Int)
findHub graph places = U.maximumBy (comparing (\(total, hub) -> (total, Down hub))) <$> U.mapM totalScore places
  where
    totalScore place = do
      node <- M.read graph.nodes place
      total <- U.foldM' (\total neighbour -> (total +) . (.score) <$> M.read graph.nodes neighbour) 0 node.neighbours
      pure (total, node.id)

hashSearch :: Graph -> Hash -> Drawing Hash
hashSearch graph hash = do
  start <- randomPlace
  lift $ do
    found <- search graph start
    final <- M.read graph.nodes (U.last found)
    (total, hub) <- findHub graph found
    pure $! hash `addInt` U.length found `addInt` final.id `addInt` hub `addInt` total

data Walk = Walk {place :: Int, hash :: Hash}

walk :: Graph -> Walk -> Drawing Walk
walk graph Walk {place, hash} = do
  next <- randomNeighbour graph place >>= maybe randomPlace pure
  node <- lift (M.read graph.nodes next)
  pure $! Walk {place = next, hash = hash `addInt` node.id}

iteration :: Graph -> Drawing Hash
iteration graph = do
  replicateM_ rewires (rewire graph)
  replicateM_ replacements (randomPlace >>= replace graph)
  searched <- foldM (\hash _ -> hashSearch graph hash) newHash [1 .. searches]
  start <- randomPlace
  walked <- foldM (\so _ -> walk graph so) Walk {place = start, hash = searched} [1 .. walkSteps]
  lift $ do
    links <- readIORef graph.links
    nextId <- readIORef graph.nextId
    pure (walked.hash `addInt` links `addInt` nextId)

main :: IO ()
main = do
  graph <- evalStateT makeGraph (newRng 1)
  run $ \i -> hashValue <$> evalStateT (iteration graph) (newRng (fromIntegral i + 10))
