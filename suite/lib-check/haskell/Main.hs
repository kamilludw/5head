module Main (main) where

import Control.Monad (replicateM)
import Control.Monad.State.Strict (evalState)
import Data.ByteString qualified as B
import Data.Vector.Unboxed qualified as U
import Data.Word (Word32)
import Lib
import Lib.Math (cos, exp, ln, sin)
import Lib.Pool (hashScreen, hourlyImpressions, makePool)
import Prelude hiding (cos, exp, sin)

main :: IO ()
main = run (pure . iteration . fromIntegral)

iteration :: Word32 -> Word32
iteration seed = hashValue (foldl' addScreen (addBytes maths bytes) (makePool 2000 seed))
  where
    (maths, bytes) = flip evalState (newRng seed) $ do
      xs <- replicateM 20000 ((\u -> (u - 0.5) * 40) <$> float)
      count <- below 1000
      drawn <- replicateM count (fromIntegral <$> below 256)
      pure (foldl' addSeries newHash xs, B.pack drawn)
    addSeries hash x = foldl' addFloat hash [sin x, cos x, exp x, ln (abs x + 1e-9)]
    addScreen hash screen = U.foldl' addInt (hashScreen hash screen) (hourlyImpressions screen)
