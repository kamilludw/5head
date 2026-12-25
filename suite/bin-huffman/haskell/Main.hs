module Main (main) where

import Control.Monad (foldM, replicateM, when, zipWithM_)
import Control.Monad.ST (ST, runST)
import Control.Monad.State.Strict (State, evalState)
import Data.Bits (countLeadingZeros, shiftL, shiftR, (.&.), (.|.))
import Data.ByteString qualified as B
import Data.List (mapAccumL)
import Data.Text qualified as T
import Data.Text.Encoding (encodeUtf8)
import Data.Vector (Vector)
import Data.Vector qualified as V
import Data.Vector.Strict.Mutable qualified as Heap
import Data.Vector.Unboxed ((!))
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable qualified as M
import Data.Word (Word16, Word8)
import Lib
import System.Exit (die)

type Bytes = U.Vector Word8

sourceSize, blocks, minBlock, blockSpread :: Int
sourceSize = 524_288
blocks = 48
minBlock = 32_768
blockSpread = 65_537

symbols, maxBits, headerSize :: Int
symbols = 256
maxBits = 12
headerSize = symbols `quot` 2

-- The tree

data Node = Node {weight :: Int, order :: Int, tree :: Tree}

data Tree = Leaf Int | Inner Tree Tree

isBefore :: Node -> Node -> Bool
isBefore a b = a.weight < b.weight || (a.weight == b.weight && a.order < b.order)

-- | A binary heap with the least node first. Its size is passed along.
type Heap s = Heap.STVector s Node

push :: Heap s -> Int -> Node -> ST s ()
push heap size node = Heap.write heap size node >> rise size
  where
    rise 0 = pure ()
    rise at = do
      let parent = (at - 1) `quot` 2
      above <- Heap.read heap parent
      when (node `isBefore` above) $ Heap.swap heap at parent >> rise parent

-- | Takes the least node out of a heap that isn't empty.
pop :: Heap s -> Int -> ST s Node
pop heap size = do
  Heap.swap heap 0 end
  sink 0
  Heap.read heap end
  where
    end = size - 1
    sink at = when (left < end) $ do
      child <- if left + 1 < end then leastOf left (left + 1) else pure left
      isLess <- isBefore <$> Heap.read heap child <*> Heap.read heap at
      when isLess $ Heap.swap heap at child >> sink child
      where
        left = 2 * at + 1
    leastOf a b = do
      isRight <- isBefore <$> Heap.read heap b <*> Heap.read heap a
      pure (if isRight then b else a)

-- | 'Nothing' if nothing was counted.
buildTree :: U.Vector Int -> Maybe Tree
buildTree counts = runST $ do
  heap <- Heap.new symbols
  zipWithM_ (push heap) [0 ..] leaves
  merge heap (length leaves) symbols
  where
    leaves = [Node {weight, order, tree = Leaf order} | (order, weight) <- zip [0 ..] (U.toList counts), weight > 0]
    merge _ 0 _ = pure Nothing
    merge heap 1 _ = Just . (.tree) <$> pop heap 1
    merge heap size order = do
      left <- pop heap size
      right <- pop heap (size - 1)
      push heap (size - 2) Node {weight = left.weight + right.weight, order, tree = Inner left.tree right.tree}
      merge heap (size - 1) (order + 1)

-- | The symbols with the lengths of their codes.
depths :: Int -> Tree -> [(Int, Int)]
depths depth (Leaf symbol) = [(symbol, max 1 depth)]
depths depth (Inner left right) = depths (depth + 1) left ++ depths (depth + 1) right

findLengths :: U.Vector Int -> U.Vector Int
findLengths counts
  | U.all (<= maxBits) lengths = lengths
  | otherwise = findLengths (U.map (\count -> (count + 1) `quot` 2) counts)
  where
    lengths = U.replicate symbols 0 U.// foldMap (depths 0) (buildTree counts)

canonicalCodes :: U.Vector Int -> U.Vector Int
canonicalCodes lengths = U.replicate symbols 0 U.// concat (snd (mapAccumL assign 0 [1 .. maxBits]))
  where
    assign next size = (first + U.length members, zip (U.toList members) [first ..])
      where
        first = 2 * next
        members = U.elemIndices size lengths

-- The bits

encode :: Bytes -> Bytes
encode input = U.create $ do
  output <- M.new (headerSize + (totalBits + 7) `quot` 8)
  U.copy (M.take headerSize output) header
  -- The lowest bits of the buffer are pending.
  let go from at buffer pending
        | pending >= 8 = do
            M.write output at (fromIntegral (buffer `shiftR` (pending - 8)))
            go from (at + 1) buffer (pending - 8)
        | from < U.length input = do
            let symbol = fromIntegral (input ! from)
                size = lengths ! symbol
            go (from + 1) at (buffer `shiftL` size .|. codes ! symbol) (pending + size)
        | pending > 0 = M.write output at (fromIntegral (buffer `shiftL` (8 - pending)))
        | otherwise = pure ()
  go 0 headerSize 0 0
  pure output
  where
    counts = U.accumulate (+) (U.replicate symbols 0) (U.map (\symbol -> (fromIntegral symbol, 1)) input)
    lengths = findLengths counts
    codes = canonicalCodes lengths
    totalBits = U.sum (U.zipWith (*) counts lengths)
    header = U.generate headerSize (\n -> fromIntegral (lengths ! (2 * n) `shiftL` 4 .|. lengths ! (2 * n + 1)))

-- | For every 12 bits the symbol they start with, and in the low four bits the length of its code.
makeTable :: U.Vector Int -> U.Vector Word16
makeTable lengths = U.create $ do
  table <- M.replicate (1 `shiftL` maxBits) 0
  U.iforM_ (U.zip (canonicalCodes lengths) lengths) $ \symbol (code, size) ->
    when (size > 0) $ do
      let free = maxBits - size
      M.set (M.slice (code `shiftL` free) (1 `shiftL` free) table) (fromIntegral (symbol `shiftL` 4 .|. size))
  pure table

decode :: Bytes -> Int -> Bytes
decode packed originalSize = U.create $ do
  output <- M.new originalSize
  let go from at buffer pending
        | at == originalSize = pure ()
        | pending < maxBits = do
            let byte = maybe 0 fromIntegral (body U.!? from)
            go (from + 1) at (buffer `shiftL` 8 .|. byte) (pending + 8)
        | otherwise = do
            let entry = table ! (buffer `shiftR` (pending - maxBits) .&. (1 `shiftL` maxBits - 1))
            M.write output at (fromIntegral (entry `shiftR` 4))
            go from (at + 1) buffer (pending - fromIntegral (entry .&. 15))
  go 0 0 0 0
  pure output
  where
    (header, body) = U.splitAt headerSize packed
    table = makeTable (U.generate symbols lengthOf)
    lengthOf symbol
      | even symbol = fromIntegral (pair `shiftR` 4)
      | otherwise = fromIntegral (pair .&. 15)
      where
        pair = header ! (symbol `quot` 2)

-- The sources

makeText :: State Rng Bytes
makeText = do
  text <- encodeUtf8 . T.concat <$> makeLines 0
  pure (U.generate sourceSize (B.index text))
  where
    makeLines size
      | size >= sourceSize = pure []
      | otherwise = do
          line <- makeLine
          (line :) <$> makeLines (size + T.length line)
    makeLine = do
      hour <- padded 2 <$> below 24
      minute <- padded 2 <$> below 60
      screen <- padded 6 <$> below 3000
      campaign <- padded 3 <$> below 80
      shown <- (7800 +) <$> below 9000
      pure (T.concat [hour, ":", minute, " SCR-", screen, " played cmp-", campaign, " for ", T.show shown, " ms\n"])
    padded width n = T.justifyRight width '0' (T.show n)

-- | Each group of 16 values is half as common as the one before.
makeResidual :: State Rng Word8
makeResidual = do
  group <- min 15 . countLeadingZeros <$> nextWord
  (\n -> fromIntegral (16 * group + n)) <$> below 16

makeMask :: State Rng Bytes
makeMask = U.take sourceSize . U.concat <$> makeRuns 0
  where
    makeRuns size
      | size >= sourceSize = pure []
      | otherwise = do
          count <- (1 +) <$> below 50_000
          value <- (\n -> fromIntegral (255 * n)) <$> below 2
          (U.replicate count value :) <$> makeRuns (size + count)

makeSources :: State Rng (Vector Bytes)
makeSources =
  V.fromList <$> sequence [makeText, U.replicateM sourceSize makeResidual, U.replicateM sourceSize makeDigit, makeMask]
  where
    makeDigit = B.index "0123456789abcdef" <$> below 16

data Block = Block {source :: Int, size :: Int, from :: Int}

drawBlock :: State Rng Block
drawBlock = do
  source <- below 4
  size <- (minBlock +) <$> below blockSpread
  from <- below (sourceSize - size)
  pure Block {source, size, from}

hashBytes :: Hash -> Bytes -> Hash
hashBytes hash bytes = U.foldl' (\h byte -> add h (fromIntegral byte)) hash bytes `addInt` U.length bytes

main :: IO ()
main = do
  allSources <- prepared (evalState makeSources (newRng 1))
  run $ \i -> do
    sources <- opaque allSources
    let roundTrip hash drawn
          | decode packed drawn.size /= block = die "a block did not survive"
          | i `rem` 8 == 7 = pure (hashBytes withLengths packed)
          | otherwise = pure (addInt withLengths (U.length packed))
          where
            block = U.slice drawn.from drawn.size (sources V.! drawn.source)
            packed = encode block
            withLengths = hashBytes hash (U.take headerSize packed)
    hashValue <$> foldM roundTrip newHash (evalState (replicateM blocks drawBlock) (newRng (fromIntegral i)))
