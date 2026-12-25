module Main (main) where

import Control.Monad (foldM, forM_)
import Control.Monad.State.Strict (State, evalState, runState)
import Data.Bits (complement, rotateR, shiftL, shiftR, xor, (.&.), (.|.))
import Data.ByteString (ByteString)
import Data.ByteString qualified as B
import Data.Vector.Unboxed (Vector, (!))
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable qualified as M
import Data.Word (Word32)
import Lib

dataSize, digests, blockSize :: Int
dataSize = 1_048_576
digests = 2000
blockSize = 64

lengthLimits :: Vector Int
lengthLimits = U.fromList [64, 512, 4096, 16_384]

-- | The state of the hash.
data Words = Words Word32 Word32 Word32 Word32 Word32 Word32 Word32 Word32

initialState :: Words
initialState = Words 0x6a09e667 0xbb67ae85 0x3c6ef372 0xa54ff53a 0x510e527f 0x9b05688c 0x1f83d9ab 0x5be0cd19

roundConstants :: Vector Word32
roundConstants =
  U.fromList
    [ 0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
      0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
      0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
      0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
      0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
      0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
      0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
      0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
    ]

readWord :: ByteString -> Int -> Word32
readWord bytes at = byte 0 `shiftL` 24 .|. byte 1 `shiftL` 16 .|. byte 2 `shiftL` 8 .|. byte 3
  where
    byte n = fromIntegral (B.index bytes (at + n))

data Hasher = Hasher
  { state :: Words,
    -- | The bytes that did not fill a block yet.
    rest :: ByteString,
    size :: Int
  }

newHasher :: Hasher
newHasher = Hasher {state = initialState, rest = B.empty, size = 0}

update :: Hasher -> ByteString -> Hasher
update hasher bytes
  | B.null hasher.rest = Hasher {state = compressAll hasher.state bytes, rest = B.copy (afterBlocks bytes), size}
  | B.length filled < blockSize = Hasher {state = hasher.state, rest = filled, size}
  | otherwise =
      Hasher {state = compressAll (compress hasher.state filled) others, rest = B.copy (afterBlocks others), size}
  where
    size = hasher.size + B.length bytes
    (first, others) = B.splitAt (blockSize - B.length hasher.rest) bytes
    filled = hasher.rest <> first

-- | What does not fill a block.
afterBlocks :: ByteString -> ByteString
afterBlocks bytes = B.drop (B.length bytes - B.length bytes `rem` blockSize) bytes

-- | Compresses the whole blocks.
compressAll :: Words -> ByteString -> Words
compressAll state bytes
  | B.length bytes < blockSize = state
  | otherwise = compressAll (compress state bytes) (B.drop blockSize bytes)

digest :: Hasher -> ByteString
digest hasher = B.pack (concatMap (bigEndian 4) [a, b, c, d, e, f, g, h])
  where
    Words a b c d e f g h = compressAll hasher.state (B.concat [hasher.rest, "\x80", B.replicate zeros 0, bitLength])
    zeros = (blockSize - 9 - B.length hasher.rest) `mod` blockSize
    bitLength = B.pack (bigEndian 8 (8 * hasher.size))
    bigEndian size n = [fromIntegral (n `shiftR` (8 * at)) | at <- [size - 1, size - 2 .. 0]]

-- | Takes the first block of the bytes.
compress :: Words -> ByteString -> Words
compress (Words a0 b0 c0 d0 e0 f0 g0 h0) block = go 0 a0 b0 c0 d0 e0 f0 g0 h0
  where
    schedule = makeSchedule block
    go :: Int -> Word32 -> Word32 -> Word32 -> Word32 -> Word32 -> Word32 -> Word32 -> Word32 -> Words
    go 64 a b c d e f g h = Words (a0 + a) (b0 + b) (c0 + c) (d0 + d) (e0 + e) (f0 + f) (g0 + g) (h0 + h)
    go t a b c d e f g h = go (t + 1) (t1 + t2) a b c (d + t1) e f g
      where
        s1 = rotateR e 6 `xor` rotateR e 11 `xor` rotateR e 25
        choice = (e .&. f) `xor` (complement e .&. g)
        t1 = h + s1 + choice + roundConstants ! t + schedule ! t
        s0 = rotateR a 2 `xor` rotateR a 13 `xor` rotateR a 22
        majority = (a .&. b) `xor` (a .&. c) `xor` (b .&. c)
        t2 = s0 + majority

makeSchedule :: ByteString -> Vector Word32
makeSchedule block = U.create $ do
  w <- M.new 64
  forM_ [0 .. 15] $ \t -> M.write w t (readWord block (4 * t))
  forM_ [16 .. 63] $ \t -> do
    early <- M.read w (t - 15)
    late <- M.read w (t - 2)
    first <- M.read w (t - 16)
    middle <- M.read w (t - 7)
    let s0 = rotateR early 7 `xor` rotateR early 18 `xor` shiftR early 3
        s1 = rotateR late 17 `xor` rotateR late 19 `xor` shiftR late 10
    M.write w t (first + s0 + middle + s1)
  pure w

sha256 :: ByteString -> ByteString
sha256 = digest . update newHasher

hmacSha256 :: ByteString -> ByteString -> ByteString
hmacSha256 key message = digest (keyed 0x5c `update` digest (keyed 0x36 `update` message))
  where
    keyed pad = newHasher `update` B.map (xor pad) keyBlock
    keyBlock = short <> B.replicate (blockSize - B.length short) 0
    short = if B.length key > blockSize then sha256 key else key

drawSlice :: ByteString -> Int -> State Rng ByteString
drawSlice bytes size = do
  from <- below (B.length bytes - size)
  pure (B.take size (B.drop from bytes))

drawDigest :: ByteString -> State Rng ByteString
drawDigest bytes = do
  limit <- (lengthLimits !) <$> below (U.length lengthLimits)
  message <- below limit >>= drawSlice bytes
  signed <- below 2
  if signed == 1
    then do
      key <- below 100 >>= drawSlice bytes . (1 +)
      pure (hmacSha256 key message)
    else pure (sha256 message)

main :: IO ()
main = do
  source <- prepared (fst (B.unfoldrN dataSize (Just . runState randomByte) (newRng 1)))
  run $ \i -> do
    bytes <- opaque source
    let addDigest hash _ = addBytes hash <$> drawDigest bytes
    pure (hashValue (evalState (foldM addDigest newHash [1 .. digests]) (newRng (fromIntegral i))))
  where
    randomByte = fromIntegral . (`shiftR` 24) <$> nextWord
