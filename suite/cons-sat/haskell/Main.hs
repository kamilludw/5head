module Main (main) where

import Control.Monad (foldM, forM, replicateM, when)
import Control.Monad.ST (ST, runST)
import Control.Monad.State.Strict (State, evalState)
import Data.Bits (complementBit, shiftR)
import Data.Int (Int8)
import Data.List (sortOn)
import Data.Ord (Down (..))
import Data.Vector.Strict (Vector, (!))
import Data.Vector.Strict qualified as V
import Data.Vector.Strict.Mutable qualified as Boxed
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable (STVector)
import Data.Vector.Unboxed.Mutable qualified as M
import Lib

decisionLimit :: Int
decisionLimit = 20_000

-- | @2 * v@ says that variable @v@ is true, @2 * v + 1@ that it is false.
type Literal = Int

isTrue, isFalse, negated :: Int -> Literal
isTrue v = 2 * v
isFalse v = 2 * v + 1
negated literal = complementBit literal 0

type Clause = U.Vector Literal

data Formula = Formula {variables :: Int, clauses :: Vector Clause}

-- Drawing

drawRandom :: State Rng Formula
drawRandom = Formula 110 <$> V.replicateM 468 (U.fromList . reverse <$> drawClause [])
  where
    -- The last literal first.
    drawClause :: [Literal] -> State Rng [Literal]
    drawClause clause
      | length clause == 3 = pure clause
      | otherwise = do
          variable <- below 110
          if any (\literal -> literal `shiftR` 1 == variable) clause
            then drawClause clause
            else do
              sign <- below 2
              drawClause (2 * variable + sign : clause)

-- | Screens in sight of each other must not show the same creative.
drawColouring :: State Rng Formula
drawColouring = do
  pairs <- replicateM 276 $ do
    a <- below screens
    b <- (\n -> (a + 1 + n) `rem` screens) <$> below (screens - 1)
    pure (a, b)
  pure
    Formula
      { variables = screens * creatives,
        clauses =
          V.fromList $
            U.singleton (isTrue (shows' 0 0))
              : [U.generate creatives (isTrue . shows' screen) | screen <- [0 .. screens - 1]]
              ++ [ U.fromList [isFalse (shows' a creative), isFalse (shows' b creative)]
                 | (a, b) <- pairs,
                   creative <- [0 .. creatives - 1]
                 ]
      }
  where
    screens = 120
    creatives = 3
    shows' screen creative = creatives * screen + creative

-- | One creative more than there are slots; no two may share one.
drawPigeonhole :: State Rng Formula
drawPigeonhole = do
  swaps <- forM [variables - 1, variables - 2 .. 1] $ \k -> (k,) <$> below (k + 1)
  let order = U.modify (\items -> mapM_ (uncurry (M.swap items)) swaps) (U.enumFromN 0 variables)
      takes pigeon hole = order U.! (holes * pigeon + hole)
  pure
    Formula
      { variables,
        clauses =
          V.fromList $
            [U.generate holes (isTrue . takes pigeon) | pigeon <- [0 .. pigeons - 1]]
              ++ [ U.fromList [isFalse (takes a hole), isFalse (takes b hole)]
                 | hole <- [0 .. holes - 1],
                   a <- [0 .. pigeons - 1],
                   b <- [a + 1 .. pigeons - 1]
                 ]
      }
  where
    pigeons = 8
    holes = 7
    variables = pigeons * holes

-- Solver

-- | What is known of a literal.
type Value = Int8

unset, true, false :: Value
unset = 0
true = 1
false = 2

-- | Per literal a growable list of the clauses that have it in one of their first two places.
data Watches s = Watches {lists :: Boxed.STVector s (STVector s Int), sizes :: STVector s Int}

data Solver s = Solver
  { values :: STVector s Value,
    clauses :: Vector (STVector s Literal),
    watches :: Watches s,
    -- | The literals set, in order.
    trail :: STVector s Literal,
    -- | The literal to try first for each variable, in the order in which they are decided.
    preferences :: U.Vector Literal
  }

data Outcome = Holds | CannotHold | GaveUp
  deriving stock (Enum, Eq)

data Counts = Counts {decisions :: Int, propagated :: Int, conflicts :: Int}

-- | The length of the trail before a decision, and whether the other value has failed already.
data Decision = Decision {mark :: Int, isTurned :: Bool}

-- | What became of a clause when one of its watched literals turned false.
data Visit = Moved | Kept | Implies Literal | Conflict

watch :: Watches s -> Literal -> Int -> ST s ()
watch Watches {lists, sizes} literal c = do
  size <- M.read sizes literal
  list <- Boxed.read lists literal
  when (size == M.length list) $ M.grow list (max 4 size) >>= Boxed.write lists literal
  roomy <- Boxed.read lists literal
  M.write roomy size c
  M.write sizes literal (size + 1)

newSolver :: Formula -> ST s (Solver s)
newSolver formula = do
  values <- M.replicate literals unset
  clauses <- V.mapM U.thaw formula.clauses
  watches <- Watches <$> Boxed.replicateM literals (M.new 0) <*> M.replicate literals 0
  V.iforM_ formula.clauses $ \c clause ->
    when (U.length clause >= 2) $ do
      watch watches (clause U.! 0) c
      watch watches (clause U.! 1) c
  trail <- M.new formula.variables
  pure Solver {values, clauses, watches, trail, preferences}
  where
    literals = 2 * formula.variables
    points =
      U.accum (+) (U.replicate literals 0) $
        [(literal, 64 `shiftR` U.length clause) | clause <- V.toList formula.clauses, literal <- U.toList clause]
    preferences = U.fromList (sortOn rank (map prefer [0 .. formula.variables - 1]))
    prefer v = if points U.! isTrue v >= points U.! isFalse v then isTrue v else isFalse v
    rank :: Literal -> (Down Int, Literal)
    rank literal = (Down (points U.! literal + points U.! negated literal), literal)

-- | The outcome, the counts and the value of each literal.
solve :: Formula -> (Outcome, Counts, U.Vector Value)
solve formula = runST $ do
  solver <- newSolver formula
  (outcome, counts) <- setUnits solver [clause U.! 0 | clause <- V.toList formula.clauses, U.length clause == 1] 0
  values <- U.freeze solver.values
  pure (outcome, counts, values)

-- | Sets the clauses of one literal, then searches. @size@ is the length of the trail.
setUnits :: Solver s -> [Literal] -> Int -> ST s (Outcome, Counts)
setUnits solver units size = case units of
  [] -> search solver none [] 0 size
  literal : rest -> do
    value <- M.read solver.values literal
    case value of
      _
        | value == true -> setUnits solver rest size
        | value == false -> pure (CannotHold, none)
        | otherwise -> set solver size literal >> setUnits solver rest (size + 1)
  where
    none = Counts {decisions = 0, propagated = 0, conflicts = 0}

-- | @done@ is how much of the trail has been propagated.
search :: Solver s -> Counts -> [Decision] -> Int -> Int -> ST s (Outcome, Counts)
search solver before open done size = do
  (isConsistent, reached) <- propagate solver done size
  let counts = before {propagated = before.propagated + reached - size}
  if isConsistent
    then nextOpen solver >>= decide counts reached
    else turnLastDecision counts {conflicts = counts.conflicts + 1} open reached
  where
    decide counts _ Nothing = pure (Holds, counts)
    decide counts reached (Just literal)
      | counts.decisions == decisionLimit = pure (GaveUp, counts)
      | otherwise = do
          set solver reached literal
          let decision = Decision {mark = reached, isTurned = False}
          search solver counts {decisions = counts.decisions + 1} (decision : open) reached (reached + 1)

    -- Goes back to the last decision with a value left to try, and tries it.
    turnLastDecision counts [] _ = pure (CannotHold, counts)
    turnLastDecision counts (Decision {mark, isTurned} : earlier) reached = do
      decided <- M.read solver.trail mark
      M.forM_ (M.slice mark (reached - mark) solver.trail) $ \literal -> do
        M.write solver.values literal unset
        M.write solver.values (negated literal) unset
      if isTurned
        then turnLastDecision counts earlier mark
        else do
          set solver mark (negated decided)
          search solver counts (Decision {mark, isTurned = True} : earlier) mark (mark + 1)

nextOpen :: Solver s -> ST s (Maybe Literal)
nextOpen solver = go 0
  where
    go n
      | n == U.length solver.preferences = pure Nothing
      | otherwise = do
          let literal = solver.preferences U.! n
          value <- M.read solver.values literal
          if value == unset then pure (Just literal) else go (n + 1)

-- | Puts the literal on the trail, at its end.
set :: Solver s -> Int -> Literal -> ST s ()
set solver end literal = do
  M.write solver.values literal true
  M.write solver.values (negated literal) false
  M.write solver.trail end literal

-- | Sets all that follows from the trail. Returns whether it did without a conflict, and the new length of the trail.
propagate :: Solver s -> Int -> Int -> ST s (Bool, Int)
propagate solver done size
  | done == size = pure (True, size)
  | otherwise = do
      falseLiteral <- negated <$> M.read solver.trail done
      -- Nothing joins this list on the way: a clause only moves to a literal that is not false.
      watchers <- Boxed.read solver.watches.lists falseLiteral
      count <- M.read solver.watches.sizes falseLiteral
      let go next kept reached
            | next == count = do
                M.write solver.watches.sizes falseLiteral kept
                propagate solver (done + 1) reached
            | otherwise = do
                c <- M.read watchers next
                visit solver c falseLiteral >>= \case
                  Moved -> go (next + 1) kept reached
                  Kept -> M.write watchers kept c >> go (next + 1) (kept + 1) reached
                  Implies literal -> do
                    set solver reached literal
                    M.write watchers kept c
                    go (next + 1) (kept + 1) (reached + 1)
                  Conflict -> do
                    let rest = count - next
                    M.move (M.slice kept rest watchers) (M.slice next rest watchers)
                    M.write solver.watches.sizes falseLiteral (kept + rest)
                    pure (False, reached)
      go 0 0 size

visit :: Solver s -> Int -> Literal -> ST s Visit
visit solver c falseLiteral = do
  start <- M.read clause 0
  when (start == falseLiteral) $ M.swap clause 0 1
  first <- M.read clause 0
  value <- M.read solver.values first
  if value == true then pure Kept else replace first value 2
  where
    clause = solver.clauses ! c
    replace first value k
      | k < M.length clause = do
          literal <- M.read clause k
          other <- M.read solver.values literal
          if other == false
            then replace first value (k + 1)
            else do
              M.swap clause 1 k
              watch solver.watches literal c
              pure Moved
      | value == false = pure Conflict
      | otherwise = pure (Implies first)

hashSolution :: Hash -> Formula -> Hash
hashSolution hash formula
  | outcome == Holds = foldl' addInt (addInt counted satisfied) model
  | otherwise = counted
  where
    (outcome, counts, values) = solve formula
    counted = foldl' addInt hash [fromEnum outcome, counts.decisions, counts.propagated, counts.conflicts]
    holds literal = values U.! literal == true
    model = map (fromEnum . holds . isTrue) [0 .. formula.variables - 1]
    satisfied = V.length (V.filter (U.any holds) formula.clauses)

main :: IO ()
main = run $ \i -> do
  let formulas = replicate 8 drawRandom ++ replicate 10 drawColouring ++ [drawPigeonhole]
      next hash draw = do
        formula <- draw
        pure $! hashSolution hash formula
  pure (hashValue (evalState (foldM next newHash formulas) (newRng (fromIntegral i))))
