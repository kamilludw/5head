-- | Plain series, so that every language returns the same bits. Good to about 1e-14.
module Lib.Math (sin, cos, exp, ln, floorDouble) where

import Prelude hiding (cos, exp, sin)

sin :: Double -> Double
sin x = r * series 20 1
  where
    turned = x - 2 * pi * floorDouble (x / (2 * pi) + 0.5)
    r
      | turned > pi / 2 = pi - turned
      | turned < -(pi / 2) = -pi - turned
      | otherwise = turned
    r2 = r * r
    series :: Double -> Double -> Double
    series n total
      | n < 2 = total
      | otherwise = series (n - 2) (1 - r2 / (n * (n + 1)) * total)

cos :: Double -> Double
cos x = sin (x + pi / 2)

exp :: Double -> Double
exp x = scale k (series 14 1)
  where
    k = floor (x / ln2 + 0.5) :: Int
    r = x - fromIntegral k * ln2
    series :: Double -> Double -> Double
    series n total
      | n < 1 = total
      | otherwise = series (n - 1) (1 + r / n * total)
    scale :: Int -> Double -> Double
    scale n total
      | n > 0 = scale (n - 1) (total * 2)
      | n < 0 = scale (n + 1) (total / 2)
      | otherwise = total

-- | For @x > 0@.
ln :: Double -> Double
ln x = 2 * z * series 25 0 + k * ln2
  where
    (m, k) = halve x 0
    z = (m - 1) / (m + 1)
    z2 = z * z
    series :: Double -> Double -> Double
    series n total
      | n < 1 = total
      | otherwise = series (n - 2) (1 / n + z2 * total)
    halve :: Double -> Double -> (Double, Double)
    halve value count
      | value > 1.5 = halve (value / 2) (count + 1)
      | value < 0.75 = halve (value * 2) (count - 1)
      | otherwise = (value, count)

ln2 :: Double
ln2 = 0.6931471805599453

-- | For values that fit an 'Int'.
floorDouble :: Double -> Double
floorDouble x = fromIntegral (floor x :: Int)
