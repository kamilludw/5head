module Main (main) where

import Control.DeepSeq (NFData)
import Control.Monad (forM_, replicateM)
import Control.Monad.ST (ST, runST)
import Control.Monad.State.Strict (State, evalState)
import Data.Bits (testBit)
import Data.Containers.ListUtils (nubOrd)
import Data.HashMap.Strict (HashMap)
import Data.HashMap.Strict qualified as HashMap
import Data.IntSet qualified as IntSet
import Data.Text (Text)
import Data.Vector qualified as Lazy
import Data.Vector.Strict (Vector)
import Data.Vector.Strict qualified as V
import Data.Vector.Strict.Mutable qualified as VM
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable (MVector)
import Data.Vector.Unboxed.Mutable qualified as M
import Data.Word (Word32)
import GHC.Generics (Generic)
import Lib
import Lib.Pool

-- | What a package can be built from: a screen, its weekly price and the segments it reaches.
data Offer = Offer {screen :: Screen, costCents :: Int, segments :: U.Vector Int}
  deriving stock (Generic)

instance NFData Offer

-- | The value was right when @round@ screens had been chosen, and can only have fallen since.
data Candidate = Candidate {offer :: Offer, value :: Int, round :: Int}

isBetterThan :: Candidate -> Candidate -> Bool
isBetterThan a b
  | left /= right = left > right
  | otherwise = a.offer.screen.id < b.offer.screen.id
  where
    left = a.value * b.offer.costCents
    right = b.value * a.offer.costCents

-- | A binary heap with the best candidate on top. Only the first @size@ items count.
data CandidateHeap s = CandidateHeap {items :: VM.MVector s Candidate, size :: Int}

fromCandidates :: Vector Candidate -> ST s (CandidateHeap s)
fromCandidates candidates = do
  items <- V.thaw candidates
  let heap = CandidateHeap {items, size = V.length candidates}
  forM_ [heap.size `quot` 2 - 1, heap.size `quot` 2 - 2 .. 0] $ \i -> VM.read items i >>= siftDown heap i
  pure heap

-- | Never holds more than it started with.
push :: Candidate -> CandidateHeap s -> ST s (CandidateHeap s)
push item heap = do
  siftUp heap.size
  pure heap {size = heap.size + 1}
  where
    siftUp 0 = VM.write heap.items 0 item
    siftUp i = do
      let above = (i - 1) `quot` 2
      parent <- VM.read heap.items above
      if item `isBetterThan` parent
        then VM.write heap.items i parent >> siftUp above
        else VM.write heap.items i item

pop :: CandidateHeap s -> ST s (Maybe (Candidate, CandidateHeap s))
pop CandidateHeap {items, size}
  | size == 0 = pure Nothing
  | otherwise = do
      top <- VM.read items 0
      final <- VM.read items (size - 1)
      let rest = CandidateHeap {items, size = size - 1}
      if size > 1 then siftDown rest 0 final else pure ()
      pure (Just (top, rest))

-- | Puts the item at this position or below it.
siftDown :: CandidateHeap s -> Int -> Candidate -> ST s ()
siftDown heap i item
  | left >= heap.size = VM.write heap.items i item
  | otherwise = do
      (child, best) <- betterChild
      if best `isBetterThan` item
        then VM.write heap.items i best >> siftDown heap child item
        else VM.write heap.items i item
  where
    left = 2 * i + 1
    right = left + 1
    betterChild = do
      onLeft <- VM.read heap.items left
      if right == heap.size
        then pure (left, onLeft)
        else do
          onRight <- VM.read heap.items right
          pure (if onRight `isBetterThan` onLeft then (right, onRight) else (left, onLeft))

segmentsPerCity, segmentCount :: Int
segmentsPerCity = 20
segmentCount = cityCount * segmentsPerCity

makeOffers :: [Screen] -> Vector Offer
makeOffers pool = V.fromList (map makeOffer pool)
  where
    -- In the order the pool first mentions them.
    cities = HashMap.fromList (zip (nubOrd (map (.city) pool)) [0 ..])
    makeOffer screen =
      Offer
        { screen,
          costCents = 1 + screen.floorCents * screen.weeklyImpressions `quot` 1000,
          segments = evalState (drawSegments (cities HashMap.! screen.city)) (newRng (fromIntegral screen.id))
        }
    drawSegments city = do
      local <- replicateM 12 ((city * segmentsPerCity +) <$> below segmentsPerCity)
      count <- (24 +) <$> below 24
      others <- replicateM count ((\u -> truncate (u * u * fromIntegral segmentCount)) <$> float)
      pure (U.fromList (IntSet.toAscList (IntSet.fromList (local ++ others))))

data Brief = Brief
  { budgetCents :: Int,
    maxPerCity :: Int,
    category :: Int,
    excludedVenue :: Text,
    -- | What reaching each segment is worth to this advertiser.
    segmentValues :: U.Vector Int
  }

drawBrief :: U.Vector Int -> State Rng Brief
drawBrief people = do
  budgetCents <- (\n -> (5 + n) * 5_000) <$> below 60
  maxPerCity <- (2 +) <$> below 8
  category <- below 24
  excludedVenue <- (venues Lazy.!) <$> below 16
  segmentValues <- U.mapM (\n -> (n *) <$> below 4) people
  pure Brief {budgetCents, maxPerCity, category, excludedVenue, segmentValues}

data Package = Package
  { -- | The latest first.
    screenIds :: [Int],
    screensChosen :: Int,
    totalCents :: Int,
    totalValue :: Int,
    segmentsCovered :: Int,
    evaluations :: Int
  }

valueOf :: MVector s Int -> Offer -> ST s Int
valueOf uncovered offer = U.foldM' (\total segment -> (total +) <$> M.read uncovered segment) 0 offer.segments

-- | Sets the value of the offer's segments to 0. Returns how many had one.
cover :: MVector s Int -> Offer -> ST s Int
cover uncovered offer = U.foldM' coverSegment 0 offer.segments
  where
    coverSegment count segment = do
      value <- M.read uncovered segment
      M.write uncovered segment 0
      pure (if value > 0 then count + 1 else count)

buildPackage :: Vector Offer -> Brief -> Package
buildPackage offers brief = runST $ do
  uncovered <- U.thaw brief.segmentValues
  candidates <- V.forM (V.filter isEligible offers) $ \offer -> do
    value <- valueOf uncovered offer
    pure Candidate {offer, value, round = 0}
  heap <- fromCandidates candidates
  choose brief uncovered heap HashMap.empty nothing
  where
    isEligible Offer {screen} =
      not (testBit screen.blockedCategories brief.category) && screen.venue /= brief.excludedVenue
    nothing =
      Package {screenIds = [], screensChosen = 0, totalCents = 0, totalValue = 0, segmentsCovered = 0, evaluations = 0}

choose :: Brief -> MVector s Int -> CandidateHeap s -> HashMap Text Int -> Package -> ST s Package
choose brief uncovered = go
  where
    go heap perCity package =
      pop heap >>= \case
        Nothing -> pure package
        Just (Candidate {offer, value, round = evaluated}, rest)
          | package.totalCents + offer.costCents > brief.budgetCents || inCity >= brief.maxPerCity ->
              go rest perCity package
          | evaluated < package.screensChosen -> do
              fresh <- valueOf uncovered offer
              let candidate = Candidate {offer, value = fresh, round = package.screensChosen}
              next <- if fresh > 0 then push candidate rest else pure rest
              go next perCity package {evaluations = package.evaluations + 1}
          | otherwise -> do
              covered <- cover uncovered offer
              go
                rest
                (HashMap.insert offer.screen.city (inCity + 1) perCity)
                package
                  { screenIds = offer.screen.id : package.screenIds,
                    screensChosen = package.screensChosen + 1,
                    totalCents = package.totalCents + offer.costCents,
                    totalValue = package.totalValue + value,
                    segmentsCovered = package.segmentsCovered + covered
                  }
          where
            inCity = HashMap.lookupDefault 0 offer.screen.city perCity

hashPackage :: Hash -> Package -> Hash
hashPackage hash package = foldl' addInt (foldl' addInt hash (reverse package.screenIds)) totals
  where
    totals = [package.totalCents, package.totalValue, package.segmentsCovered, package.evaluations]

iteration :: Vector Offer -> U.Vector Int -> Word32 -> Word32
iteration offers people seed = hashValue (foldl' hashPackage newHash (map (buildPackage offers) briefs))
  where
    briefs = evalState (replicateM 24 (drawBrief people)) (newRng seed)

main :: IO ()
main = do
  offers <- prepared (makeOffers (Lazy.toList (makePool 5_000 3)))
  people <- prepared (evalState (U.replicateM segmentCount ((200 +) <$> below 5000)) (newRng 3))
  run $ \i -> do
    (everything, everyone) <- opaque (offers, people)
    pure (iteration everything everyone (fromIntegral i))
