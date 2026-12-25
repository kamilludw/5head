module Utf (Bytes, Decoded (..), replacement, decodeUtf8, putUtf8, encodeUtf16, utf16ToUtf8) where

import Control.Monad.ST (ST)
import Data.Bits (shiftL, shiftR, (.&.), (.|.))
import Data.Vector.Unboxed (Vector, (!))
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable (STVector)
import Data.Vector.Unboxed.Mutable qualified as M
import Data.Word (Word32, Word8)

type Bytes = Vector Word8

replacement :: Word32
replacement = 0xfffd

data Decoded = Decoded {replacements :: Int, codePoints :: Vector Word32}

-- | Replaces every maximal subpart of a bad sequence with one U+FFFD.
decodeUtf8 :: Bytes -> Decoded
decodeUtf8 bytes = uncurry Decoded $ U.createT $ do
  out <- M.new (U.length bytes)
  let go at used replaced
        | at == U.length bytes = pure (replaced, M.take used out)
        | lead < 0x80 = M.write out used (fromIntegral lead) >> go (at + 1) (used + 1) replaced
        | lead < 0xc2 = bad (at + 1)
        | lead < 0xe0 = follow (at + 1) 1 (lead .&. 0x1f) 0x80 0xbf
        | lead == 0xe0 = follow (at + 1) 2 0 0xa0 0xbf
        | lead == 0xed = follow (at + 1) 2 0xd 0x80 0x9f
        | lead < 0xf0 = follow (at + 1) 2 (lead .&. 0x0f) 0x80 0xbf
        | lead == 0xf0 = follow (at + 1) 3 0 0x90 0xbf
        | lead < 0xf4 = follow (at + 1) 3 (lead .&. 0x07) 0x80 0xbf
        | lead == 0xf4 = follow (at + 1) 3 4 0x80 0x8f
        | otherwise = bad (at + 1)
        where
          lead = bytes ! at
          bad next = M.write out used replacement >> go next (used + 1) (replaced + 1)
          follow next missing start low high = case continue next missing (fromIntegral start) low high of
            Whole end codePoint -> M.write out used codePoint >> go end (used + 1) replaced
            Broken end -> bad end
  go 0 0 0
  where
    -- The next byte must lie between the two bounds.
    continue :: Int -> Int -> Word32 -> Word8 -> Word8 -> Sequence
    continue at 0 codePoint _ _ = Whole at codePoint
    continue at missing codePoint low high
      | at < U.length bytes && low <= byte && byte <= high =
          continue (at + 1) (missing - 1) (codePoint `shiftL` 6 .|. fromIntegral (byte .&. 0x3f)) 0x80 0xbf
      | otherwise = Broken at
      where
        byte = bytes ! at

-- | A code point or a part of one, with the position behind it.
data Sequence = Whole Int Word32 | Broken Int

-- | Writes the code point at a position and returns the next one.
putUtf8 :: STVector s Word8 -> Int -> Word32 -> ST s Int
putUtf8 out at codePoint
  | codePoint < 0x80 = put 0 codePoint >> pure (at + 1)
  | codePoint < 0x800 = put 0 (0xc0 .|. shiftR codePoint 6) >> continuation 1 0 >> pure (at + 2)
  | codePoint < 0x10000 =
      put 0 (0xe0 .|. shiftR codePoint 12) >> continuation 1 6 >> continuation 2 0 >> pure (at + 3)
  | otherwise =
      put 0 (0xf0 .|. shiftR codePoint 18) >> continuation 1 12 >> continuation 2 6 >> continuation 3 0 >> pure (at + 4)
  where
    put n byte = M.write out (at + n) (fromIntegral byte)
    continuation n shift = put n (0x80 .|. (shiftR codePoint shift .&. 0x3f))

-- | Little-endian.
encodeUtf16 :: Vector Word32 -> Bytes
encodeUtf16 codePoints = U.create $ do
  out <- M.new (4 * U.length codePoints)
  let putUnit at unit = do
        M.write out at (fromIntegral unit)
        M.write out (at + 1) (fromIntegral (shiftR unit 8))
      put at codePoint
        | codePoint < 0x10000 = putUnit at codePoint >> pure (at + 2)
        | otherwise = do
            let offset = codePoint - 0x10000
            putUnit at (0xd800 .|. shiftR offset 10)
            putUnit (at + 2) (0xdc00 .|. (offset .&. 0x3ff))
            pure (at + 4)
  size <- U.foldM' put 0 codePoints
  pure (M.take size out)

-- | For well-formed little-endian UTF-16.
utf16ToUtf8 :: Bytes -> Bytes
utf16ToUtf8 bytes = U.create $ do
  out <- M.new (U.length bytes `quot` 2 * 3)
  let go at used
        | at == U.length bytes = pure (M.take used out)
        | unit >= 0xd800 && unit <= 0xdbff = do
            let low = unitAt (at + 2)
            putUtf8 out used (0x10000 + shiftL (unit .&. 0x3ff) 10 + (low .&. 0x3ff)) >>= go (at + 4)
        | otherwise = putUtf8 out used unit >>= go (at + 2)
        where
          unit = unitAt at
  go 0 0
  where
    unitAt at = fromIntegral (bytes ! at) .|. shiftL (fromIntegral (bytes ! (at + 1))) 8
