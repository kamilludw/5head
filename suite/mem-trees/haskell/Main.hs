module Main (main) where

import Control.DeepSeq (NFData)
import Control.Monad (foldM, replicateM)
import Control.Monad.State.Strict (State, evalState)
import Data.Word (Word32)
import GHC.Generics (Generic)
import Lib

largeDepth, descents, descentSteps :: Int
largeDepth = 22
descents = 20
descentSteps = 8

-- | Depth and number of trees; about the same number of nodes for each depth.
batches :: [(Int, Int)]
batches = [(4, 16_000), (8, 1240), (12, 100), (16, 8)]

data Tree = Missing | Node {value :: Word32, left :: Tree, right :: Tree}
  deriving stock (Generic)

instance NFData Tree

grow :: Int -> State Rng Tree
grow depth = do
  value <- fromIntegral <$> below 1_000_000
  left <- growChild
  right <- growChild
  pure $! Node {value, left, right}
  where
    growChild
      | depth == 0 = pure Missing
      | otherwise = do
          isMissing <- (== 0) <$> below 16
          if isMissing then pure Missing else grow (depth - 1)

count :: Tree -> Int
count Missing = 0
count (Node _ left right) = 1 + count left + count right

-- | Depends on every value and on the shape.
mix :: Tree -> Word32
mix Missing = 1
mix (Node value left right) = value + 31 * mix left + 17 * mix right

descend :: Int -> Tree -> State Rng Tree
descend steps tree = case tree of
  Node _ left right | steps > 0 -> do
    goesLeft <- (== 0) <$> below 2
    case if goesLeft then left else right of
      Missing -> pure tree
      child -> descend (steps - 1) child
  _ -> pure tree

hashTree :: Hash -> Int -> State Rng Hash
hashTree hash depth = do
  tree <- grow depth
  pure $! hash `addInt` count tree `add` mix tree

iteration :: Tree -> State Rng Hash
iteration large = do
  hash <- foldM hashTree newHash (concatMap (\(depth, trees) -> replicate trees depth) batches)
  found <- replicateM descents (descend descentSteps large)
  pure (foldl' add hash (map mix found))

main :: IO ()
main = do
  tree <- prepared (evalState (grow largeDepth) (newRng 1))
  run $ \i -> do
    large <- opaque tree
    pure (hashValue (evalState (iteration large) (newRng (fromIntegral i + 10))))
