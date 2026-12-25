module Main (main) where

import Control.Monad (foldM, forM_, replicateM)
import Control.Monad.ST (ST, runST)
import Control.Monad.State.Strict (State, evalState)
import Data.Bits (bit, complement, countTrailingZeros, popCount, testBit, (.&.), (.|.))
import Data.Vector (Vector, (!))
import Data.Vector qualified as V
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable (STVector)
import Data.Vector.Unboxed.Mutable qualified as M
import Data.Word (Word32)
import Lib
import Lib.Pool (Screen (..), makePool)

instances, nodeLimit, advertisers, categories, slackSeconds :: Int
instances = 250
nodeLimit = 2_000
advertisers = 16
-- Few, so that they get in each other's way.
categories = 12
-- A creative may leave this much of its slot unused.
slackSeconds = 5

data Creative = Creative
  { advertiser :: Int,
    category :: Int,
    seconds :: Int,
    -- | Most and least plays in one pass of the loop.
    most :: Int,
    least :: Int
  }

data Pin = Pin {slot :: Int, creative :: Int}

-- | A loop to fill: the last slot is followed by the first. At most 32 creatives, so that a set of them fits a word.
data Loop = Loop
  { slotSeconds :: U.Vector Int,
    creatives :: Vector Creative,
    -- | Bit @c@ is set if category @c@ may not run on this screen.
    blockedCategories :: Int,
    -- | Pairs of categories that may not share a loop.
    exclusions :: [(Int, Int)],
    pins :: [Pin]
  }

fits :: Int -> Creative -> Bool
fits slotLength creative = creative.seconds <= slotLength && slotLength <= creative.seconds + slackSeconds

drawSeconds :: State Rng Int
drawSeconds = (U.fromList [10, 10, 10, 15, 15, 20] U.!) <$> below 6

drawLoop :: Int -> State Rng Loop
drawLoop blockedCategories = do
  slots <- (20 +) <$> below 9
  slotSeconds <- U.replicateM slots drawSeconds
  categoryOf <- U.replicateM advertisers (below categories)
  count <- (24 +) <$> below 9
  creatives <- V.replicateM count (drawCreative (3600 `quot` U.sum slotSeconds) categoryOf)
  exclusions <- replicateM 2 $ do
    category <- below categories
    other <- below (categories - 1)
    pure (category, (category + 1 + other) `rem` categories)
  pinCount <- below 4
  drawn <- replicateM pinCount $ do
    creative <- below count
    slot <- below slots
    pure Pin {slot, creative}
  let keep pins pin
        | hasRoom && all (\earlier -> earlier.slot /= pin.slot) pins = pins ++ [pin]
        | otherwise = pins
        where
          hasRoom = fits (slotSeconds U.! pin.slot) (creatives ! pin.creative)
  pure Loop {slotSeconds, creatives, blockedCategories, exclusions, pins = foldl' keep [] drawn}
  where
    drawCreative loopsPerHour categoryOf = do
      advertiser <- below advertisers
      seconds <- drawSeconds
      most <- (\plays -> (10 + plays) `quot` loopsPerHour) <$> below 30
      guaranteed <- (\plays -> max 0 (plays - 5)) <$> below 8
      let category = categoryOf U.! advertiser
          -- Nobody guarantees plays that a cap or the screen forbids.
          least = if testBit blockedCategories category then 0 else min guaranteed most
      pure Creative {advertiser, category, seconds, most, least}

-- | One bit per creative.
type CreativeSet = Word32

members :: CreativeSet -> [Int]
members 0 = []
members set = countTrailingZeros set : members (set .&. (set - 1))

setOf :: (Creative -> Bool) -> Vector Creative -> CreativeSet
setOf test = V.ifoldl' (\set c creative -> if test creative then set .|. bit c else set) 0

-- | Backtracking with forward checking: every open slot keeps the set of creatives that may still go there.
data Solver s = Solver
  { creatives :: Vector Creative,
    -- | For each creative, the creatives it keeps out of the next slot, of the next two, and of the whole loop.
    sameCategory :: U.Vector CreativeSet,
    sameAdvertiser :: U.Vector CreativeSet,
    excluded :: U.Vector CreativeSet,
    -- | The creative in each slot, or 'open'.
    placed :: STVector s Int,
    domains :: STVector s CreativeSet,
    plays :: STVector s Int
  }

open :: Int
open = -1

-- | A slot and its domain before the change.
data Change = Change {slot :: Int, domain :: CreativeSet}

data Outcome = Solved | Infeasible | GaveUp
  deriving stock (Enum, Eq)

data Result = Result {outcome :: Outcome, nodes :: Int}

newSolver :: Loop -> ST s (Solver s)
newSolver Loop {slotSeconds, creatives, blockedCategories, exclusions} = do
  placed <- M.replicate (U.length slotSeconds) open
  domains <- U.thaw (U.map (\slotLength -> setOf (\c -> fits slotLength c && mayRun c) creatives) slotSeconds)
  plays <- M.replicate (V.length creatives) 0
  pure
    Solver
      { creatives,
        sameCategory = sets (\a b -> a.category == b.category),
        sameAdvertiser = sets (\a b -> a.advertiser == b.advertiser),
        excluded = sets (\a b -> any (`elem` exclusions) [(a.category, b.category), (b.category, a.category)]),
        placed,
        domains,
        plays
      }
  where
    mayRun c = c.most > 0 && not (testBit blockedCategories c.category)
    sets related = U.convert (V.map (\a -> setOf (related a) creatives) creatives)

-- | The result, and the creative in each slot.
solve :: Loop -> (Result, U.Vector Int)
solve l = runST $ do
  solver <- newSolver l
  isFeasible <- placePins solver l.pins
  result <- if isFeasible then search solver 0 else pure Result {outcome = Infeasible, nodes = 0}
  placed <- U.freeze solver.placed
  pure (result, placed)

placePins :: Solver s -> [Pin] -> ST s Bool
placePins solver [] = meetsMinimums solver
placePins solver (Pin {slot, creative} : rest) = do
  domain <- M.read solver.domains slot
  isPlaced <- if testBit domain creative then fst <$> place solver slot creative else pure False
  if isPlaced then placePins solver rest else pure False

-- | Takes and returns the number of placements tried.
search :: Solver s -> Int -> ST s Result
search solver before = tightestSlot solver >>= maybe (pure Result {outcome = Solved, nodes = before}) fill
  where
    fill slot = do
      domain <- M.read solver.domains slot
      owed <- owedCreatives solver
      try slot (members (domain .&. owed) ++ members (domain .&. complement owed)) before
    try _ [] nodes = pure Result {outcome = Infeasible, nodes}
    try slot (creative : rest) nodes
      | nodes == nodeLimit = pure Result {outcome = GaveUp, nodes}
      | otherwise = do
          let tried = nodes + 1
          (hasCandidates, changes) <- place solver slot creative
          isPossible <- if hasCandidates then meetsMinimums solver else pure False
          result <- if isPossible then search solver tried else pure Result {outcome = Infeasible, nodes = tried}
          if result.outcome /= Infeasible
            then pure result
            else do
              undo solver slot creative changes
              try slot rest result.nodes

-- | The open slot with the fewest candidates; the first of equals.
tightestSlot :: Solver s -> ST s (Maybe Int)
tightestSlot solver = go 0 Nothing maxBound
  where
    go slot tightest fewest
      | slot == M.length solver.placed = pure tightest
      | otherwise = do
          creative <- M.read solver.placed slot
          candidates <- popCount <$> M.read solver.domains slot
          if creative == open && candidates < fewest
            then go (slot + 1) (Just slot) candidates
            else go (slot + 1) tightest fewest

owedCreatives :: Solver s -> ST s CreativeSet
owedCreatives solver = V.ifoldM' add' 0 solver.creatives
  where
    add' owed c creative = do
      plays <- M.read solver.plays c
      pure (if plays < creative.least then owed .|. bit c else owed)

-- | Fills a slot and narrows the open ones. Returns whether each of them still has a candidate, and the changes, the
-- last one first.
place :: Solver s -> Int -> Int -> ST s (Bool, [Change])
place solver slot c = do
  M.write solver.placed slot c
  plays <- (+ 1) <$> M.read solver.plays c
  M.write solver.plays c plays
  let usedUp = if plays == (solver.creatives ! c).most then bit c else 0
      everywhere = usedUp .|. solver.excluded U.! c
      narrow other trail
        | other == size = pure (True, trail)
        | otherwise = do
            creative <- M.read solver.placed other
            domain <- M.read solver.domains other
            let left = domain .&. complement (everywhere .|. barredAt (abs (slot - other)))
            if creative /= open || left == domain
              then narrow (other + 1) trail
              else do
                M.write solver.domains other left
                let changes = Change {slot = other, domain} : trail
                if left == 0 then pure (False, changes) else narrow (other + 1) changes
  narrow 0 []
  where
    size = M.length solver.placed
    barredAt apart
      | distance == 1 = solver.sameCategory U.! c .|. solver.sameAdvertiser U.! c
      | distance == 2 = solver.sameAdvertiser U.! c
      | otherwise = 0
      where
        distance = min apart (size - apart)

undo :: Solver s -> Int -> Int -> [Change] -> ST s ()
undo solver slot creative changes = do
  forM_ changes $ \change -> M.write solver.domains change.slot change.domain
  M.modify solver.plays (subtract 1) creative
  M.write solver.placed slot open

-- | Whether the open slots still have room for every play that is owed.
meetsMinimums :: forall s. Solver s -> ST s Bool
meetsMinimums solver = do
  room <- M.foldl' (\n creative -> if creative == open then n + 1 else n) 0 solver.placed
  go room 0 0
  where
    go :: Int -> Int -> Int -> ST s Bool
    go room c totalOwed
      | c == V.length solver.creatives = pure (totalOwed <= room)
      | otherwise = do
          owed <- ((solver.creatives ! c).least -) <$> M.read solver.plays c
          candidates <- if owed > 0 then slotsFor c else pure 0
          if candidates < owed then pure False else go room (c + 1) (totalOwed + max 0 owed)
    slotsFor c = M.ifoldM' (accepts c) 0 solver.placed
    accepts :: Int -> Int -> Int -> Int -> ST s Int
    accepts c count slot creative = do
      domain <- M.read solver.domains slot
      pure (if creative == open && testBit domain c then count + 1 else count)

hashLoop :: Vector Screen -> Hash -> Int -> State Rng Hash
hashLoop pool hash _ = do
  screen <- (pool !) <$> below (V.length pool)
  l <- drawLoop screen.blockedCategories
  let (Result {outcome, nodes}, placed) = solve l
      counted = hash `addInt` fromEnum outcome `addInt` nodes
  pure $! if outcome == Solved then U.foldl' addInt counted placed else counted

main :: IO ()
main = do
  pool <- prepared (makePool 2_000 5)
  run $ \i -> do
    screens <- opaque pool
    pure (hashValue (evalState (foldM (hashLoop screens) newHash [1 .. instances]) (newRng (fromIntegral i))))
