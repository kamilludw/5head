module Main (main) where

import Control.Monad (foldM, foldM_, replicateM)
import Control.Monad.ST (ST, runST)
import Control.Monad.State.Strict (StateT, evalStateT, lift, state)
import Data.Bits (rotateL, shiftL, shiftR, xor, (.&.), (.|.))
import Data.ByteString (ByteString)
import Data.ByteString qualified as B
import Data.ByteString.Builder (toLazyByteString, word64LE)
import Data.Vector.Algorithms.Intro qualified as Intro
import Data.Vector.Unboxed (Vector, (!))
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable (STVector)
import Data.Vector.Unboxed.Mutable qualified as M
import Data.Word (Word32, Word64)
import Lib

bufferWords, blockCount, blockBytes, keyCount, bucketCount, idCount, nodeCount :: Int
bufferWords = 65_536
blockCount = 8000
blockBytes = 256
keyCount = 160_000
bucketCount = 64
idCount = 500_000
nodeCount = 4

prime1, prime2, prime3, prime4, prime5 :: Word64
prime1 = 0x9e3779b185ebca87
prime2 = 0xc2b2ae3d27d4eb4f
prime3 = 0x165667b19e3779f9
prime4 = 0x85ebca77c2b2ae63
prime5 = 0x27d4eb2f165667c5

fnvOffset, fnvPrime :: Word64
fnvOffset = 0xcbf29ce484222325
fnvPrime = 0x100000001b3

clockStart, sequenceMask, nodeMask :: Word64
clockStart = 1_700_000_000_000
sequenceMask = 4095
nodeMask = 1023

clockSteps :: Vector Int
clockSteps = U.fromList [-2, 1, 2, 3]

timeShift, nodeShift :: Int
timeShift = 22
nodeShift = 12

newtype SplitMix64 = SplitMix64 Word64

type Random s = StateT SplitMix64 (ST s)

next :: Random s Word64
next = state $ \(SplitMix64 before) ->
  let now = before + 0x9e3779b97f4a7c15
      z1 = (now `xor` (now `shiftR` 30)) * 0xbf58476d1ce4e5b9
      z2 = (z1 `xor` (z1 `shiftR` 27)) * 0x94d049bb133111eb
      z3 = z2 `xor` (z2 `shiftR` 31)
   in z3 `seq` (z3, SplitMix64 now)

littleEndian :: ByteString -> Word64
littleEndian = B.foldr' (\byte word -> word `shiftL` 8 .|. fromIntegral byte) 0

mixLane :: Word64 -> Word64 -> Word64
mixLane lane word = rotateL (lane + word * prime2) 31 * prime1

mergeLane :: Word64 -> Word64 -> Word64
mergeLane hash lane = (hash `xor` mixLane 0 lane) * prime1 + prime4

data Lanes = Lanes Word64 Word64 Word64 Word64

xxHash64 :: Word64 -> ByteString -> Word64
xxHash64 seed bytes = avalanche (mixRest (start + fromIntegral (B.length bytes)) rest)
  where
    (start, rest)
      | B.length bytes < 32 = (seed + prime5, bytes)
      | otherwise = mixStripes (Lanes (seed + prime1 + prime2) (seed + prime2) seed (seed - prime1)) bytes

-- | The hash of all stripes of 32 bytes, and what comes after them.
mixStripes :: Lanes -> ByteString -> (Word64, ByteString)
mixStripes (Lanes a b c d) bytes
  | B.length bytes < 32 = (foldl' mergeLane joined [a, b, c, d], bytes)
  | otherwise = mixStripes (Lanes (mixed a 0) (mixed b 8) (mixed c 16) (mixed d 24)) (B.drop 32 bytes)
  where
    joined = rotateL a 1 + rotateL b 7 + rotateL c 12 + rotateL d 18
    mixed lane at = mixLane lane (littleEndian (B.take 8 (B.drop at bytes)))

mixRest :: Word64 -> ByteString -> Word64
mixRest hash bytes
  | B.length bytes >= 8 = mixRest (rotateL (hash `xor` mixLane 0 (word 8)) 27 * prime1 + prime4) (B.drop 8 bytes)
  | B.length bytes >= 4 = mixRest (rotateL (hash `xor` (word 4 * prime1)) 23 * prime2 + prime3) (B.drop 4 bytes)
  | otherwise = B.foldl' (\h byte -> rotateL (h `xor` (fromIntegral byte * prime5)) 11 * prime1) hash bytes
  where
    word size = littleEndian (B.take size bytes)

avalanche :: Word64 -> Word64
avalanche h0 = h2 `xor` (h2 `shiftR` 32)
  where
    h1 = (h0 `xor` (h0 `shiftR` 33)) * prime2
    h2 = (h1 `xor` (h1 `shiftR` 29)) * prime3

fnv1a :: ByteString -> Word64
fnv1a = B.foldl' (\hash byte -> (hash `xor` fromIntegral byte) * fnvPrime) fnvOffset

add64 :: Hash -> Word64 -> Hash
add64 hash n = hash `add` fromIntegral (n `shiftR` 32) `add` fromIntegral n

-- | The bytes that a random number points to with its high half.
sliceAt :: ByteString -> Word64 -> Int -> ByteString
sliceAt buffer word size = B.take size (B.drop start buffer)
  where
    start = fromIntegral ((word `shiftR` 32) `rem` fromIntegral (B.length buffer - blockBytes))

data Digests = Digests {digest :: Word64, hash :: Hash}

hashBlocks :: ByteString -> Hash -> Random s Hash
hashBlocks buffer start = (.hash) <$> foldM block (Digests 0 start) [1 .. blockCount]
  where
    block before _ = do
      word <- next
      let digest = xxHash64 before.digest (sliceAt buffer word (fromIntegral (word `rem` fromIntegral blockBytes)))
      pure $! Digests digest (add64 before.hash digest)

countKeys :: ByteString -> Hash -> Random s Hash
countKeys buffer start = do
  buckets <- M.replicate bucketCount 0
  let count total _ = do
        word <- next
        let key = fnv1a (sliceAt buffer word (8 + fromIntegral (word `rem` 24)))
        M.modify buckets (+ 1) (fromIntegral (key `shiftR` 58))
        pure $! total + key
  total <- foldM count 0 [1 .. keyCount]
  counts <- U.freeze buckets
  pure (U.foldl' addInt start counts `add64` total)

-- | The last millisecond and sequence number of every node.
type Nodes s = STVector s (Word64, Word64)

-- | Ids grow with time, and never repeat for a node even if the clock goes back.
nextId :: Nodes s -> Word64 -> Int -> ST s Word64
nextId nodes clock node = do
  (lastTime, lastNumber) <- M.read nodes node
  let (time, number)
        | clock > lastTime = (clock, 0)
        | lastNumber < sequenceMask = (lastTime, lastNumber + 1)
        | otherwise = (lastTime + 1, 0)
  M.write nodes node (time, number)
  pure $! time `shiftL` timeShift .|. fromIntegral node `shiftL` nodeShift .|. number

makeIds :: Hash -> Random s Hash
makeIds start = do
  nodes <- M.replicate nodeCount (0, 0)
  ids <- M.new idCount
  let make clock n = do
        word <- next
        let !now
              | word `shiftR` 51 == 0 = clock + fromIntegral (clockSteps ! fromIntegral (word `shiftR` 2 .&. 3))
              | otherwise = clock
        lift (nextId nodes now (fromIntegral (word .&. 3)) >>= M.write ids n)
        pure now
  foldM_ make clockStart [0 .. idCount - 1]
  lift $ do
    Intro.sort ids
    milliseconds <- M.replicate nodeCount 0
    highest <- M.replicate nodeCount 0
    let unpack folded made = do
          let node = fromIntegral (made `shiftR` nodeShift .&. nodeMask)
              number = fromIntegral (made .&. sequenceMask)
          M.modify milliseconds (if number == 0 then (+ 1) else (+ 0)) node
          M.modify highest (max number) node
          pure $! (folded `xor` made) * fnvPrime
    folded <- M.foldM' unpack 0 ids
    perNode <- U.zip <$> U.freeze milliseconds <*> U.freeze highest
    pure (U.foldl' (\h (used, most) -> h `addInt` used `addInt` most) (add64 start folded) perNode)

iteration :: Word32 -> Word32
iteration i = runST (evalStateT work (SplitMix64 (fromIntegral i)))
  where
    work :: Random s Word32
    work = do
      buffer <- B.toStrict . toLazyByteString . foldMap word64LE <$> replicateM bufferWords next
      hashValue <$> (hashBlocks buffer newHash >>= countKeys buffer >>= makeIds)

main :: IO ()
main = run (pure . iteration . fromIntegral)
