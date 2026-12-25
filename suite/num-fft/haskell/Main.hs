module Main (main) where

import Control.DeepSeq (NFData)
import Control.Monad (forM_, replicateM, when)
import Control.Monad.ST (ST)
import Control.Monad.State.Strict (State, evalState)
import Data.Bits (xor, (.&.), (.|.))
import Data.Vector.Unboxed (Vector, (!))
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable (MVector)
import Data.Vector.Unboxed.Mutable qualified as M
import Data.Word (Word32)
import GHC.Generics (Generic)
import Lib
import Lib.Math (cos, sin)
import Prelude hiding (cos, sin)

signalSize, matrixSize, blockSize :: Int
signalSize = 65_536
matrixSize = 256
blockSize = 64

data Fft = Fft {size :: Int, cosines :: Vector Double, sines :: Vector Double}
  deriving stock (Generic)

instance NFData Fft

-- | The size must be a power of two.
makeFft :: Int -> Fft
makeFft size = Fft {size, cosines = U.map cos angles, sines = U.map sin angles}
  where
    angles = U.generate (size `quot` 2) (\k -> 2 * pi * fromIntegral k / fromIntegral size)

forward, inverse :: Fft -> MVector s Double -> MVector s Double -> ST s ()
forward fft = transform fft (-1)
inverse fft re im = do
  transform fft 1 re im
  forM_ [re, im] $ \part ->
    forM_ [0 .. fft.size - 1] $ M.modify part (/ fromIntegral fft.size)

transform :: Fft -> Double -> MVector s Double -> MVector s Double -> ST s ()
transform fft sign re im = do
  reverseBits re
  reverseBits im
  forM_ (takeWhile (< fft.size) (iterate (* 2) 1)) $ \half -> do
    let stride = fft.size `quot` (2 * half)
    forM_ [0, 2 * half .. fft.size - 1] $ \start ->
      forM_ [start .. start + half - 1] $ \a -> do
        let b = a + half
            wr = fft.cosines ! ((a - start) * stride)
            wi = sign * fft.sines ! ((a - start) * stride)
        aRe <- M.read re a
        aIm <- M.read im a
        bRe <- M.read re b
        bIm <- M.read im b
        let tr = wr * bRe - wi * bIm
            ti = wr * bIm + wi * bRe
        M.write re b (aRe - tr)
        M.write im b (aIm - ti)
        M.write re a (aRe + tr)
        M.write im a (aIm + ti)

-- | Moves every element to the index with its bits in reverse order.
reverseBits :: MVector s Double -> ST s ()
reverseBits values = go 1 0
  where
    size = M.length values
    go !i !before = when (i < size) $ do
      let j = increment before (size `quot` 2)
      when (i < j) (M.swap values i j)
      go (i + 1) j
    -- Adds one to a number whose bits are in reverse order.
    increment :: Int -> Int -> Int
    increment !j !bit
      | j .&. bit /= 0 = increment (j `xor` bit) (bit `quot` 2)
      | otherwise = j .|. bit

lowPass :: Fft -> Vector Double -> Int -> Vector Double
lowPass fft signal cutoff = U.modify filtered signal
  where
    filtered :: MVector s Double -> ST s ()
    filtered re = do
      im <- M.replicate fft.size 0
      forward fft re im
      forM_ [re, im] $ \part -> M.set (M.slice (cutoff + 1) (fft.size - 2 * cutoff - 1) part) 0
      inverse fft re im

-- | The product of two square matrices, stored row by row.
multiply :: Int -> Vector Double -> Vector Double -> Vector Double
multiply n a b = U.create $ do
  c <- M.replicate (n * n) 0
  forM_ blocks $ \blockI ->
    forM_ blocks $ \blockK ->
      forM_ blocks $ \blockJ ->
        forM_ [blockI .. blockI + blockSize - 1] $ \i ->
          forM_ [blockK .. blockK + blockSize - 1] $ \k -> do
            let factor = a ! (i * n + k)
            forM_ [blockJ .. blockJ + blockSize - 1] $ \j ->
              M.modify c (+ factor * b ! (k * n + j)) (i * n + j)
  pure c
  where
    blocks = [0, blockSize .. n - 1]

noise :: Int -> State Rng (Vector Double)
noise size = U.replicateM size (subtract 0.5 <$> float)

iteration :: Fft -> Word32 -> Word32
iteration fft seed = hashValue (foldl' (U.foldl' addFloat) newHash (map (uncurry (lowPass fft)) signals ++ [multiply matrixSize a b]))
  where
    (signals, a, b) = flip evalState (newRng seed) $ do
      drawn <- replicateM 3 ((,) <$> noise fft.size <*> ((1 +) <$> below (fft.size `quot` 2 - 1)))
      (drawn,,) <$> noise (matrixSize * matrixSize) <*> noise (matrixSize * matrixSize)

main :: IO ()
main = do
  twiddles <- prepared (makeFft signalSize)
  run $ \i -> do
    fft <- opaque twiddles
    pure (iteration fft (fromIntegral i))
