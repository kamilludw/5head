module Main (main) where

import Control.Monad (foldM, forM, forM_, replicateM)
import Control.Monad.ST (ST, runST)
import Control.Monad.State.Strict (State, evalState)
import Data.Bits (bit, complement, countTrailingZeros, popCount, (.&.), (.|.))
import Data.Vector.Strict (Vector, (!))
import Data.Vector.Strict qualified as V
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable (STVector)
import Data.Vector.Unboxed.Mutable qualified as M
import Data.Word (Word16, Word8)
import Lib

puzzleCount, solves, cells, units :: Int
puzzleCount = 300
solves = 1_500
cells = 81
units = 27

-- | A digit for each cell, row by row; 0 is open.
type Digits = U.Vector Word8

-- | A set of digits; bit @d - 1@ is digit @d@.
type Mask = Word16

allDigits :: Mask
allDigits = 0b1_1111_1111

-- | The row, the column and the box of each cell, as units: rows 0-8, columns 9-17, boxes 18-26.
unitsOf :: U.Vector (Int, Int, Int)
unitsOf = U.generate cells $ \cell ->
  let (row, column) = cell `quotRem` 9 in (row, 9 + column, 18 + row `quot` 3 * 3 + column `quot` 3)

-- | The cells of each unit, ascending.
cellsOf :: Vector (U.Vector Int)
cellsOf = V.generate units $ \unit ->
  U.findIndices (\(row, column, box) -> unit == row || unit == column || unit == box) unitsOf

-- | The number of open cells is passed along beside it.
data Board s = Board
  { digits :: STVector s Word8,
    -- | For each unit the digits it has.
    used :: STVector s Mask
  }

-- | Also returns the number of open cells.
newBoard :: Digits -> ST s (Board s, Int)
newBoard digits = do
  board <- Board <$> M.replicate cells 0 <*> M.replicate units 0
  U.iforM_ digits $ \cell digit ->
    if digit == 0 then pure () else place board cell (bit (fromIntegral digit - 1))
  pure (board, U.length (U.filter (== 0) digits))

copyBoard :: Board s -> ST s (Board s)
copyBoard board = Board <$> M.clone board.digits <*> M.clone board.used

isOpen :: Board s -> Int -> ST s Bool
isOpen board cell = (== 0) <$> M.read board.digits cell

-- | Places the only digit of the mask.
place :: Board s -> Int -> Mask -> ST s ()
place board cell mask = do
  M.write board.digits cell (fromIntegral (countTrailingZeros mask) + 1)
  let (row, column, box) = unitsOf U.! cell
  M.modify board.used (.|. mask) row
  M.modify board.used (.|. mask) column
  M.modify board.used (.|. mask) box

-- | The digits that may go in an open cell.
candidates :: Board s -> Int -> ST s Mask
candidates board cell = do
  let (row, column, box) = unitsOf U.! cell
  inRow <- M.read board.used row
  inColumn <- M.read board.used column
  inBox <- M.read board.used box
  pure (allDigits .&. complement (inRow .|. inColumn .|. inBox))

-- | Places what follows from the rules. Takes and returns the number of open cells; 'Nothing' if that leads nowhere.
propagate :: Board s -> Int -> ST s (Maybe Int)
propagate board before =
  placeNakedSingles board before >>= \case
    Nothing -> pure Nothing
    Just between ->
      placeHiddenSingles board between >>= \case
        Just after | after /= before -> propagate board after
        result -> pure result

placeNakedSingles :: Board s -> Int -> ST s (Maybe Int)
placeNakedSingles board = go 0
  where
    go cell open
      | cell == cells = pure (Just open)
      | otherwise = do
          isCellOpen <- isOpen board cell
          mask <- if isCellOpen then candidates board cell else pure allDigits
          case popCount mask of
            0 -> pure Nothing
            1 -> place board cell mask >> go (cell + 1) (open - 1)
            _ -> go (cell + 1) open

placeHiddenSingles :: forall s. Board s -> Int -> ST s (Maybe Int)
placeHiddenSingles board = goUnit 0
  where
    goUnit :: Int -> Int -> ST s (Maybe Int)
    goUnit unit open
      | unit == units = pure (Just open)
      | otherwise = do
          (once, twice) <- collect unit 0 0 0
          used <- M.read board.used unit
          let hidden = once .&. complement twice
          if once .|. used /= allDigits
            then pure Nothing
            else if hidden == 0 then goUnit (unit + 1) open else placeIn unit hidden 0 open

    -- The digits that are candidates in at least one cell of the unit, and in at least two.
    collect :: Int -> Int -> Mask -> Mask -> ST s (Mask, Mask)
    collect unit n !once !twice
      | n == 9 = pure (once, twice)
      | otherwise = do
          let cell = cellsOf ! unit U.! n
          isCellOpen <- isOpen board cell
          mask <- if isCellOpen then candidates board cell else pure 0
          collect unit (n + 1) (once .|. mask) (twice .|. once .&. mask)

    placeIn :: Int -> Mask -> Int -> Int -> ST s (Maybe Int)
    placeIn unit hidden n open
      | n == 9 = goUnit (unit + 1) open
      | otherwise = do
          let cell = cellsOf ! unit U.! n
          isCellOpen <- isOpen board cell
          mask <- if isCellOpen then (hidden .&.) <$> candidates board cell else pure 0
          case popCount mask of
            0 -> placeIn unit hidden (n + 1) open
            1 -> place board cell mask >> placeIn unit hidden (n + 1) (open - 1)
            _ -> pure Nothing

-- | The open cell with the fewest candidates; the first of equals.
tightestCell :: Board s -> ST s Int
tightestCell board = go 0 0 maxBound
  where
    go cell tightest fewest
      | cell == cells = pure tightest
      | otherwise = do
          isCellOpen <- isOpen board cell
          count <- if isCellOpen then popCount <$> candidates board cell else pure maxBound
          if count < fewest then go (cell + 1) cell count else go (cell + 1) tightest fewest

data Search = Search {guesses :: Int, solutions :: [Digits]}

-- | Looks for solutions until it has @limit@ of them.
solve :: Int -> Digits -> Search
solve limit puzzle = runST $ do
  (board, open) <- newBoard puzzle
  visit limit Search {guesses = 0, solutions = []} board open

visit :: forall s. Int -> Search -> Board s -> Int -> ST s Search
visit limit search board before =
  propagate board before >>= \case
    Nothing -> pure search
    Just 0 -> do
      solution <- U.freeze board.digits
      pure search {solutions = search.solutions ++ [solution]}
    Just open -> do
      cell <- tightestCell board
      candidates board cell >>= try cell open search
  where
    try :: Int -> Int -> Search -> Mask -> ST s Search
    try _ _ found 0 = pure found
    try cell open found rest = do
      next <- copyBoard board
      place next cell (rest .&. (-rest))
      after <- visit limit found {guesses = found.guesses + 1} next (open - 1)
      if length after.solutions == limit then pure after else try cell open after (rest .&. (rest - 1))

shuffled :: (U.Unbox a) => U.Vector a -> State Rng (U.Vector a)
shuffled items = do
  swaps <- forM [U.length items - 1, U.length items - 2 .. 1] $ \i -> (i,) <$> below (i + 1)
  pure $! U.modify (\mutable -> forM_ swaps (uncurry (M.swap mutable))) items

makePuzzle :: State Rng Digits
makePuzzle = do
  seeds <- forM [18, 22, 26] $ \unit -> U.zip (cellsOf ! unit) <$> shuffled (U.enumFromN 1 9)
  order <- shuffled (U.enumFromN 0 cells)
  case (solve 1 (U.replicate cells 0 `U.update` U.concat seeds)).solutions of
    [solution] -> pure $! U.foldl' clear solution order
    _ -> error "three boxes can always be filled up"
  where
    clear puzzle cell
      | length (solve 2 cleared).solutions == 2 = puzzle
      | otherwise = cleared
      where
        cleared = puzzle U.// [(cell, 0)]

-- | An order of the rows, or columns, that keeps those of a box together.
drawOrder :: State Rng (U.Vector Int)
drawOrder = do
  bands <- shuffled (U.enumFromN 0 3)
  U.concat <$> forM (U.toList bands) (\band -> U.map (band * 3 +) <$> shuffled (U.enumFromN 0 3))

-- | The same puzzle to a mathematician, another one to the solver.
disguise :: Digits -> State Rng Digits
disguise puzzle = do
  isTransposed <- (== 1) <$> below 2
  rows <- drawOrder
  columns <- drawOrder
  digits <- shuffled (U.enumFromN 1 9)
  pure $! U.generate cells $ \cell ->
    let row = rows U.! (cell `quot` 9)
        column = columns U.! (cell `rem` 9)
        digit = puzzle U.! (if isTransposed then column * 9 + row else row * 9 + column)
     in if digit == 0 then 0 else digits U.! (fromIntegral digit - 1)

hashSearch :: Hash -> Search -> Hash
hashSearch hash search = case search.solutions of
  first : _ -> U.foldl' (\h digit -> addInt h (fromIntegral digit)) counted first
  [] -> error "every puzzle has a solution"
  where
    counted = hash `addInt` search.guesses `addInt` length search.solutions

main :: IO ()
main = do
  puzzles <- prepared (V.fromList (evalState (replicateM puzzleCount makePuzzle) (newRng 1)))
  run $ \i -> do
    known <- opaque puzzles
    let next hash _ = do
          puzzle <- (known !) <$> below puzzleCount
          disguised <- disguise puzzle
          pure $! hashSearch hash (solve 2 disguised)
    pure (hashValue (evalState (foldM next newHash [1 .. solves]) (newRng (fromIntegral i))))
