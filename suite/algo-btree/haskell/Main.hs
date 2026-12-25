module Main (main) where

import Control.Monad (foldM)
import Control.Monad.State.Strict (State, evalState)
import Data.Vector.Generic qualified as G
import Data.Vector.Strict qualified as V
import Data.Vector.Unboxed qualified as U
import Lib

degree, minKeys, maxKeys :: Int
degree = 16
minKeys = degree - 1
maxKeys = 2 * degree - 1

keyCount, loads, churns, scans, scanWidth :: Int
keyCount = 150_000
loads = 90_000
churns = 150_000
scans = 750
scanWidth = 2_000

-- | @children ! k@ holds what lies between @keys ! (k - 1)@ and @keys ! k@; a leaf has none.
data Node = Node {keys :: U.Vector Int, values :: U.Vector Int, children :: V.Vector Node}

empty :: Node
empty = Node {keys = U.empty, values = U.empty, children = V.empty}

isLeaf :: Node -> Bool
isLeaf node = V.null node.children

insertAt :: (G.Vector v a) => Int -> a -> v a -> v a
insertAt at item items = G.concat [G.take at items, G.singleton item, G.drop at items]

removeAt :: (G.Vector v a) => Int -> v a -> v a
removeAt at items = G.concat [G.take at items, G.drop (at + 1) items]

replaceAt :: (G.Vector v a) => Int -> a -> v a -> v a
replaceAt at item items = items G.// [(at, item)]

-- | The place of the first key that is not below this one.
lowerBound :: Int -> U.Vector Int -> Int
lowerBound key keys = go 0 (U.length keys)
  where
    go low high
      | low == high = low
      | keys U.! middle < key = go (middle + 1) high
      | otherwise = go low middle
      where
        middle = (low + high) `quot` 2

-- | Where the key is, or else the child that it belongs in.
data Place = Here Int | Below Int

find :: Int -> Node -> Place
find key node
  | at < U.length node.keys && node.keys U.! at == key = Here at
  | otherwise = Below at
  where
    at = lowerBound key node.keys

get :: Int -> Node -> Maybe Int
get key node = case find key node of
  Here at -> Just (node.values U.! at)
  Below at
    | isLeaf node -> Nothing
    | otherwise -> get key (node.children V.! at)

-- | Returns the value replaced.
insert :: Int -> Int -> Node -> (Maybe Int, Node)
insert key value root
  | U.length new.keys > maxKeys = (replaced, splitChild 0 empty {children = V.singleton new})
  | otherwise = (replaced, new)
  where
    (replaced, new) = insertBelow key value root

-- | May return a node with one key too many.
insertBelow :: Int -> Int -> Node -> (Maybe Int, Node)
insertBelow key value node = case find key node of
  Here at -> (Just (node.values U.! at), node {values = replaceAt at value node.values})
  Below at
    | isLeaf node -> (Nothing, node {keys = insertAt at key node.keys, values = insertAt at value node.values})
    | U.length child.keys > maxKeys -> (replaced, splitChild at grown)
    | otherwise -> (replaced, grown)
    where
      (replaced, child) = insertBelow key value (node.children V.! at)
      grown = node {children = replaceAt at child node.children}

splitChild :: Int -> Node -> Node
splitChild at node =
  Node
    { keys = insertAt at (child.keys U.! degree) node.keys,
      values = insertAt at (child.values U.! degree) node.values,
      children = insertAt (at + 1) right (replaceAt at left node.children)
    }
  where
    child = node.children V.! at
    left =
      Node
        { keys = U.take degree child.keys,
          values = U.take degree child.values,
          children = V.take (degree + 1) child.children
        }
    right =
      Node
        { keys = U.drop (degree + 1) child.keys,
          values = U.drop (degree + 1) child.values,
          children = V.drop (degree + 1) child.children
        }

-- | Returns the value removed, unless the key is missing.
remove :: Int -> Node -> Maybe (Int, Node)
remove key root = fmap lower <$> removeBelow key root
  where
    lower new
      | U.null new.keys && not (isLeaf new) = V.head new.children
      | otherwise = new

-- | May return a node with one key too few.
removeBelow :: Int -> Node -> Maybe (Int, Node)
removeBelow key node = case find key node of
  Here at
    | isLeaf node -> Just (node.values U.! at, node {keys = removeAt at node.keys, values = removeAt at node.values})
    | otherwise ->
        let (lastKey, lastValue, child) = removeLast (node.children V.! at)
            replaced = node {keys = replaceAt at lastKey node.keys, values = replaceAt at lastValue node.values}
         in Just (node.values U.! at, withChild at child replaced)
  Below at
    | isLeaf node -> Nothing
    | otherwise -> fmap (\child -> withChild at child node) <$> removeBelow key (node.children V.! at)

-- | The last key and value, and the node without them.
removeLast :: Node -> (Int, Int, Node)
removeLast node
  | isLeaf node = (U.last node.keys, U.last node.values, node {keys = U.init node.keys, values = U.init node.values})
  | otherwise = (key, value, withChild at child node)
  where
    at = V.length node.children - 1
    (key, value, child) = removeLast (node.children V.! at)

-- | Puts the changed child back. If it has too few keys, it gets one from a sibling, or the two are merged.
withChild :: Int -> Node -> Node -> Node
withChild at child node
  | U.length child.keys >= minKeys = changed
  | at > 0 && hasSpare (at - 1) = moveRight (at - 1) changed
  | at < U.length node.keys && hasSpare (at + 1) = moveLeft at changed
  | otherwise = mergeAround (max 0 (at - 1)) changed
  where
    changed = node {children = replaceAt at child node.children}
    hasSpare sibling = U.length (node.children V.! sibling).keys > minKeys

-- | The last entry of the child left of key @at@ goes up, and that key down to the right.
moveRight :: Int -> Node -> Node
moveRight at node =
  Node
    { keys = replaceAt at (U.last left.keys) node.keys,
      values = replaceAt at (U.last left.values) node.values,
      children = node.children V.// [(at, shorter), (at + 1, longer)]
    }
  where
    left = node.children V.! at
    right = node.children V.! (at + 1)
    kept = V.length left.children - 1
    shorter = Node {keys = U.init left.keys, values = U.init left.values, children = V.take kept left.children}
    longer =
      Node
        { keys = U.cons (node.keys U.! at) right.keys,
          values = U.cons (node.values U.! at) right.values,
          children = V.drop kept left.children V.++ right.children
        }

-- | The first entry of the child right of key @at@ goes up, and that key down to the left.
moveLeft :: Int -> Node -> Node
moveLeft at node =
  Node
    { keys = replaceAt at (U.head right.keys) node.keys,
      values = replaceAt at (U.head right.values) node.values,
      children = node.children V.// [(at, longer), (at + 1, shorter)]
    }
  where
    left = node.children V.! at
    right = node.children V.! (at + 1)
    shorter = Node {keys = U.tail right.keys, values = U.tail right.values, children = V.drop 1 right.children}
    longer =
      Node
        { keys = U.snoc left.keys (node.keys U.! at),
          values = U.snoc left.values (node.values U.! at),
          children = left.children V.++ V.take 1 right.children
        }

mergeAround :: Int -> Node -> Node
mergeAround at node =
  Node
    { keys = removeAt at node.keys,
      values = removeAt at node.values,
      children = removeAt (at + 1) (replaceAt at merged node.children)
    }
  where
    left = node.children V.! at
    right = node.children V.! (at + 1)
    merged =
      Node
        { keys = U.concat [left.keys, U.singleton (node.keys U.! at), right.keys],
          values = U.concat [left.values, U.singleton (node.values U.! at), right.values],
          children = left.children V.++ right.children
        }

-- | Calls back with every entry with @from <= key < to@ in ascending order, and with what the last call returned.
scan :: Int -> Int -> (a -> Int -> Int -> a) -> a -> Node -> a
scan from to visit start node = go (lowerBound from node.keys) start
  where
    go at !before
      | at == U.length node.keys || node.keys U.! at >= to = below'
      | otherwise = go (at + 1) (visit below' (node.keys U.! at) (node.values U.! at))
      where
        below' = if isLeaf node then before else scan from to visit before (node.children V.! at)

height :: Node -> Int
height node = if isLeaf node then 1 else 1 + height (V.head node.children)

countNodes :: Node -> Int
countNodes node = 1 + V.sum (V.map countNodes node.children)

-- | The hash of all results, the number of inserts, and the tree.
data Progress = Progress {hash :: Hash, inserts :: Int, tree :: Node}

insertNext :: Progress -> Int -> Progress
insertNext progress key = Progress {hash = addValue progress.hash replaced, inserts = progress.inserts + 1, tree}
  where
    (replaced, tree) = insert key progress.inserts progress.tree

removeNext :: Progress -> Int -> Progress
removeNext progress key = case remove key progress.tree of
  Nothing -> progress {hash = addValue progress.hash Nothing}
  Just (value, tree) -> progress {hash = addValue progress.hash (Just value), tree}

addValue :: Hash -> Maybe Int -> Hash
addValue hash = maybe (addInt hash (-1)) (addInt hash)

load, churn :: Progress -> Int -> State Rng Progress
load progress _ = do
  key <- below keyCount
  pure $! insertNext progress key
churn progress _ = do
  kind <- below 4
  key <- below keyCount
  pure $! case kind of
    0 -> insertNext progress key
    1 -> progress {hash = addValue progress.hash (get key progress.tree)}
    _ -> removeNext progress key

data Totals = Totals {count :: Int, total :: Int}

scanNext :: Node -> Hash -> Int -> State Rng Hash
scanNext tree hash _ = do
  from <- below keyCount
  width <- below scanWidth
  let include before _ value = Totals {count = before.count + 1, total = before.total + value}
      totals = scan from (from + 1 + width) include Totals {count = 0, total = 0} tree
  pure $! hash `addInt` totals.count `addInt` totals.total

everySecond :: [a] -> [a]
everySecond (_ : item : rest) = item : everySecond rest
everySecond _ = []

iteration :: State Rng Hash
iteration = do
  loaded <- foldM load Progress {hash = newHash, inserts = 0, tree = empty} [1 .. loads]
  churned <- foldM churn loaded [1 .. churns]
  scanned <- foldM (scanNext churned.tree) churned.hash [1 .. scans]
  let keys = reverse (scan 0 keyCount (\found key _ -> key : found) [] churned.tree)
      Progress {hash, tree} = foldl' removeNext churned {hash = scanned} (everySecond keys)
      measured = hash `addInt` height tree `addInt` countNodes tree
  pure $! scan 0 keyCount (\h key value -> h `addInt` key `addInt` value) measured tree

main :: IO ()
main = run $ \i -> pure (hashValue (evalState iteration (newRng (fromIntegral i))))
