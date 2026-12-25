module Main (main) where

import Control.DeepSeq (NFData)
import Control.Monad (foldM, forM_)
import Control.Monad.ST (ST, runST)
import Control.Monad.State.Strict (State, StateT, evalState, evalStateT, lift)
import Data.Int (Int32)
import Data.List (mapAccumL)
import Data.Vector qualified as V
import Data.Vector.Unboxed (Vector, (!))
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable (MVector)
import Data.Vector.Unboxed.Mutable qualified as M
import Data.Word (Word32)
import GHC.Generics (Generic)
import Lib
import Lib.Math (exp, ln)
import Prelude hiding (exp)

trainingRows, heldOutRows, epochs, binCount, tagCount, numericFeatures, firstTag, firstNumeric, featureCount :: Int
trainingRows = 50_000
heldOutRows = 10_000
epochs = 4
binCount = 10
tagCount = 32
numericFeatures = 2
firstTag = 1 + sum fieldSizes
firstNumeric = firstTag + tagCount
featureCount = firstNumeric + numericFeatures

-- | Values per field: country, venue, hour, weekday, format, category, city, campaign, creative, screen.
fieldSizes :: [Int]
fieldSizes = [12, 16, 24, 7, 5, 24, 120, 500, 2000, 10_000]

sigmoid :: Double -> Double
sigmoid x = 1 / (1 + exp (-x))

type Weights = Vector Double

-- | The features of a row, each with its value.
type Entries = Vector (Int32, Double)

-- | Row @r@ has the entries from @starts ! r@ to @starts ! (r + 1)@.
data SparseRows = SparseRows {starts :: Vector Int, entries :: Entries, accepted :: Vector Bool}
  deriving stock (Generic)

instance NFData SparseRows

entriesOf :: SparseRows -> Int -> Entries
entriesOf rows row = U.slice start (rows.starts ! (row + 1) - start) rows.entries
  where
    start = rows.starts ! row

makeRows :: SparseRows
makeRows =
  SparseRows
    { starts = U.scanl' (+) 0 (V.convert (V.map (U.length . fst) rows)),
      entries = U.concat (map fst (V.toList rows)),
      accepted = V.convert (V.map (\(entries, luck) -> luck < predict hidden entries) rows)
    }
  where
    hidden = evalState (U.replicateM featureCount drawWeight) (newRng 1)
    drawWeight = (\a b c -> (a + b + c - 1.5) * 1.2) <$> float <*> float <*> float
    rows = evalState (V.replicateM (trainingRows + heldOutRows) ((,) <$> drawEntries <*> float)) (newRng 2)

drawEntries :: State Rng Entries
drawEntries = do
  fields <- traverse drawField (snd (mapAccumL (\first size -> (first + size, (first, size))) 1 fieldSizes))
  start <- below tagCount
  tags <- below 5
  numbers <- traverse drawNumber [0 .. numericFeatures - 1]
  pure (U.fromList ([(0, 1)] ++ fields ++ [(fromIntegral (firstTag + (start + 7 * k) `rem` tagCount), 1) | k <- [0 .. tags - 1]] ++ numbers))
  where
    drawField :: (Int, Int) -> State Rng (Int32, Double)
    drawField (first, size) = (\u -> (fromIntegral (first + truncate (u * u * fromIntegral size)), 1)) <$> float
    drawNumber n = (\u -> (fromIntegral (firstNumeric + n), u * 2 - 1)) <$> float

predict :: Weights -> Entries -> Double
predict weights = sigmoid . U.foldl' (\score (feature, value) -> score + weights ! fromIntegral feature * value) 0

-- | One step of gradient descent.
learn :: MVector s Double -> Double -> Double -> Entries -> Bool -> ST s ()
learn weights rate decay entries accepted = do
  score <- U.foldM' (\score (feature, value) -> (\w -> score + w * value) <$> M.read weights (fromIntegral feature)) 0 entries
  let slope = sigmoid score - (if accepted then 1 else 0)
  U.forM_ entries $ \(feature, value) ->
    M.modify weights (\w -> w - rate * (slope * value + decay * w)) (fromIntegral feature)

shuffle :: MVector s Int -> StateT Rng (ST s) ()
shuffle order = forM_ [M.length order - 1, M.length order - 2 .. 1] $ \k ->
  below (k + 1) >>= lift . M.swap order k

-- | The held-out rows, each as its prediction and whether it was accepted.
predictHeldOut :: SparseRows -> Weights -> Vector (Double, Bool)
predictHeldOut rows weights = U.generate heldOutRows ((\row -> (predict weights (entriesOf rows row), rows.accepted ! row)) . (trainingRows +))

hashEvaluation :: Hash -> Vector (Double, Bool) -> Hash
hashEvaluation hash predictions = hash `addFloat` (loss / fromIntegral heldOutRows) `addInt` right
  where
    loss = U.foldl' (\total (p, accepted) -> total - ln (max 1e-15 (if accepted then p else 1 - p))) 0 predictions
    right = U.length (U.filter (\(p, accepted) -> (p >= 0.5) == accepted) predictions)

-- | Per bin its rows, how many of them were accepted and the sum of the predictions.
calibrate :: Vector (Double, Bool) -> Vector (Int, Int, Double)
calibrate predictions = U.accumulate addRow (U.replicate binCount (0, 0, 0)) (U.map (\(p, accepted) -> (binOf p, (p, accepted))) predictions)
  where
    binOf p = min (binCount - 1) (truncate (p * fromIntegral binCount))
    addRow (rows, accepted, predicted) (p, isAccepted) = (rows + 1, accepted + fromEnum isAccepted, predicted + p)

iteration :: SparseRows -> Word32 -> Word32
iteration rows seed = runST $ flip evalStateT (newRng seed) $ do
  startRate <- (\u -> 0.05 + u * 0.15) <$> float
  decay <- (* 0.001) <$> float
  weights <- lift (M.replicate featureCount 0)
  order <- lift (U.thaw (U.enumFromN 0 trainingRows))
  let runEpoch hash epoch = do
        shuffle order
        lift $ do
          forM_ [0 .. trainingRows - 1] $ \n -> do
            row <- M.read order n
            let rate = startRate / (1 + fromIntegral (epoch * trainingRows + n) / fromIntegral trainingRows)
            learn weights rate decay (entriesOf rows row) (rows.accepted ! row)
          hashEvaluation hash . predictHeldOut rows <$> U.freeze weights
  evaluated <- foldM runEpoch newHash [0 .. epochs - 1]
  trained <- lift (U.freeze weights)
  let hashBin hash (count, accepted, predicted) = hash `addInt` count `addInt` accepted `addFloat` predicted
      calibrated = U.foldl' hashBin evaluated (calibrate (predictHeldOut rows trained))
  pure (hashValue (U.foldl' addFloat calibrated trained))

main :: IO ()
main = do
  rows <- prepared makeRows
  run $ \i -> do
    known <- opaque rows
    pure (iteration known (fromIntegral i))
