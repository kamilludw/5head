module Main (main) where

import Control.Monad (foldM, forM, forM_, unless, when)
import Control.Monad.ST (ST, runST)
import Control.Monad.State.Strict (State, evalState)
import Data.Vector.Strict (Vector, (!))
import Data.Vector.Strict qualified as V
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable (STVector)
import Data.Vector.Unboxed.Mutable qualified as M
import Lib

programmes, campaigns, screens, stations, pivotLimit :: Int
programmes = 36
campaigns = 10
screens = 24
-- The first screens are at stations.
stations = 8
pivotLimit = 5_000

epsilon, infeasibleAbove :: Double
-- What is nearer to 0 than this counts as 0.
epsilon = 1e-9
infeasibleAbove = 1e-7

data Relation = AtMost | AtLeast | Equal
  deriving stock (Eq)

-- | A sum of variables times coefficients, compared with a limit of at least 0.
data Constraint = Constraint {coefficients :: U.Vector Double, relation :: Relation, limit :: Double}

-- | Maximise the objective over variables of at least 0.
data Programme = Programme {objective :: U.Vector Double, constraints :: [Constraint]}

data Campaign = Campaign {number :: Int, goal :: Double, stationShare :: Double, budgetFactor :: Double}

data Pair = Pair {campaign :: Int, screen :: Int, attention :: Double, price :: Double}

drawProgramme :: State Rng Programme
drawProgramme = do
  capacities <- forM [1 .. screens] $ \_ -> between 20 60
  drawn <- forM [0 .. campaigns - 1] drawCampaign
  let pairs = V.fromList (concatMap snd drawn)
      sumOver coefficient = U.convert (V.map coefficient pairs)
      ofScreen (s, limit) =
        Constraint {coefficients = sumOver (\pair -> if pair.screen == s then 1 else 0), relation = AtMost, limit}
      ofCampaign (c, own) =
        [ Constraint {coefficients = sumOver (\pair -> if isOwn pair then 1 else 0), relation = Equal, limit = c.goal},
          Constraint
            { coefficients = sumOver (\pair -> if isOwn pair && pair.screen < stations then 1 else 0),
              relation = AtLeast,
              limit = c.stationShare * c.goal
            },
          Constraint
            { coefficients = sumOver (\pair -> if isOwn pair then pair.price else 0),
              relation = AtMost,
              limit = c.budgetFactor * c.goal * foldl' (+) 0 (map (.price) own) / fromIntegral (max 1 (length own))
            }
        ]
        where
          isOwn pair = pair.campaign == c.number
  pure
    Programme
      { objective = sumOver (.attention),
        constraints = map ofScreen (zip [0 ..] capacities) ++ concatMap ofCampaign drawn
      }
  where
    drawCampaign number = do
      goal <- between 30 90
      stationShare <- between 0.1 0.3
      budgetFactor <- between 0.8 0.3
      pairs <- forM [0 .. screens - 1] $ \screen -> do
        mayRun <- (< 45) <$> below 100
        if mayRun
          then do
            attention <- between 1 9
            price <- between 2 8
            pure [Pair {campaign = number, screen, attention, price}]
          else pure []
      pure (Campaign {number, goal, stationShare, budgetFactor}, concat pairs)

-- | At least @low@, and less than @width@ above it.
between :: Double -> Double -> State Rng Double
between low width = (\u -> low + width * u) <$> float

data Outcome = Optimal | Infeasible | Unbounded | GaveUp
  deriving stock (Enum, Eq)

data Solution = Solution
  { outcome :: Outcome,
    pivots :: Int,
    -- | What the objective gains per unit of each column; column 0 is minus its value.
    gains :: U.Vector Double,
    -- | The value of each variable of the programme.
    values :: U.Vector Double
  }

-- | Column 0 holds the limits, then come the variables, the slacks and the artificials.
data Tableau s = Tableau
  { rows :: Vector (STVector s Double),
    -- | The column of the basic variable of each row.
    basis :: STVector s Int
  }

newTableau :: Programme -> Int -> Int -> ST s (Tableau s)
newTableau programme firstArtificial width = do
  (rows, basis) <- unzip <$> go (1 + U.length programme.objective) firstArtificial programme.constraints
  Tableau (V.fromList rows) <$> U.thaw (U.fromList basis)
  where
    go _ _ [] = pure []
    go slack artificial (Constraint {coefficients, relation, limit} : rest) = do
      row <- M.replicate width 0
      M.write row 0 limit
      U.copy (M.slice 1 (U.length coefficients) row) coefficients
      unless (relation == Equal) $ M.write row slack (if relation == AtMost then 1 else -1)
      unless (relation == AtMost) $ M.write row artificial 1
      let nextSlack = if relation == Equal then slack else slack + 1
          nextArtificial = if relation == AtMost then artificial else artificial + 1
      ((row, if relation == AtMost then slack else artificial) :) <$> go nextSlack nextArtificial rest

solve :: Programme -> Solution
solve programme = runST $ do
  tableau <- newTableau programme firstArtificial width
  let shortfall = U.generate width (\column -> if column < firstArtificial then 0 else -1)
  (feasible, left, pivots) <- maximise tableau shortfall 0
  missing <- M.read left 0
  if feasible /= Optimal || missing > infeasibleAbove
    then finish tableau (if feasible == Optimal then Infeasible else feasible) left pivots
    else do
      swaps <- swapArtificials tableau left firstArtificial
      let real = tableau {rows = V.map (M.take firstArtificial) tableau.rows}
          costs = U.concat [U.singleton 0, programme.objective, U.replicate (width - 1 - variables) 0]
      (outcome, gains, total) <- maximise real costs (pivots + swaps)
      finish real outcome gains total
  where
    variables = U.length programme.objective
    count test = length (filter (test . (.relation)) programme.constraints)
    firstArtificial = 1 + variables + count (/= Equal)
    width = firstArtificial + count (/= AtMost)
    finish :: Tableau s -> Outcome -> STVector s Double -> Int -> ST s Solution
    finish tableau outcome gains pivots = do
      basis <- U.freeze tableau.basis
      limits <- V.mapM (`M.read` 0) tableau.rows
      let basic = [(column - 1, value) | (column, value) <- zip (U.toList basis) (V.toList limits), column <= variables]
      total <- U.freeze gains
      pure Solution {outcome, pivots, gains = total, values = U.replicate variables 0 U.// basic}

-- | Pivots until no column gains any more. Takes the number of pivots so far; returns the outcome, the gains and the
-- number of pivots.
maximise :: Tableau s -> U.Vector Double -> Int -> ST s (Outcome, STVector s Double, Int)
maximise tableau costs before = do
  gains <- U.thaw (U.take (M.length (tableau.rows ! 0)) costs)
  V.iforM_ tableau.rows $ \r row -> do
    column <- M.read tableau.basis r
    subtractMultiple gains (costs U.! column) row
  let go pivots =
        enteringColumn gains >>= \case
          Nothing -> pure (Optimal, gains, pivots)
          Just entering ->
            leavingRow tableau entering >>= \case
              Nothing -> pure (Unbounded, gains, pivots)
              Just leaving
                | pivots == pivotLimit -> pure (GaveUp, gains, pivots)
                | otherwise -> pivot tableau gains leaving entering >> go (pivots + 1)
  go before

firstColumn :: (Double -> Bool) -> STVector s Double -> ST s (Maybe Int)
firstColumn test row = go 1
  where
    go column
      | column == M.length row = pure Nothing
      | otherwise = do
          value <- M.read row column
          if test value then pure (Just column) else go (column + 1)

enteringColumn :: STVector s Double -> ST s (Maybe Int)
enteringColumn = firstColumn (> epsilon)

leavingRow :: Tableau s -> Int -> ST s (Maybe Int)
leavingRow tableau entering = go 0 Nothing (1 / 0) 0
  where
    -- The basic variable of the best row breaks ties.
    go r best smallest variable
      | r == V.length tableau.rows = pure best
      | otherwise = do
          let row = tableau.rows ! r
          element <- M.read row entering
          if element <= epsilon
            then go (r + 1) best smallest variable
            else do
              ratio <- (/ element) <$> M.read row 0
              column <- M.read tableau.basis r
              if ratio < smallest || ratio == smallest && column < variable
                then go (r + 1) (Just r) ratio column
                else go (r + 1) best smallest variable

pivot :: Tableau s -> STVector s Double -> Int -> Int -> ST s ()
pivot tableau gains r column = do
  let pivotRow = tableau.rows ! r
  element <- M.read pivotRow column
  forM_ [0 .. M.length pivotRow - 1] $ M.modify pivotRow (/ element)
  V.iforM_ tableau.rows $ \other row -> when (other /= r) $ do
    factor <- M.read row column
    subtractMultiple row factor pivotRow
  factor <- M.read gains column
  subtractMultiple gains factor pivotRow
  M.write tableau.basis r column

-- | Swaps the artificials that are still in the basis for real columns, where there are any. Returns the number of
-- pivots.
swapArtificials :: Tableau s -> STVector s Double -> Int -> ST s Int
swapArtificials tableau gains firstArtificial = foldM swap 0 [0 .. V.length tableau.rows - 1]
  where
    swap swaps r = do
      basic <- M.read tableau.basis r
      replacement <-
        if basic < firstArtificial
          then pure Nothing
          else firstColumn (\value -> abs value > epsilon) (M.take firstArtificial (tableau.rows ! r))
      case replacement of
        Nothing -> pure swaps
        Just column -> (swaps + 1) <$ pivot tableau gains r column

subtractMultiple :: STVector s Double -> Double -> STVector s Double -> ST s ()
subtractMultiple row factor other =
  unless (factor == 0) $
    forM_ [0 .. M.length row - 1] $ \column -> do
      value <- M.read other column
      M.modify row (subtract (factor * value)) column

hashSolution :: Hash -> Programme -> Hash
hashSolution hash programme = case solution.outcome of
  Infeasible -> addRounded counted (solution.gains U.! 0)
  -- The rows of the screens come first, so their slacks do too.
  Optimal -> foldl' addRounded counted (-(solution.gains U.! 0) : U.toList solution.values ++ shadowPrices)
  _ -> counted
  where
    solution = solve programme
    counted = hash `addInt` fromEnum solution.outcome `addInt` solution.pivots
    shadowPrices = map negate (U.toList (U.slice (1 + U.length programme.objective) screens solution.gains))

addRounded :: Hash -> Double -> Hash
addRounded hash x = addInt hash (floor (x * 1e6 + 0.5))

main :: IO ()
main = run $ \i -> do
  let next hash _ = do
        programme <- drawProgramme
        pure $! hashSolution hash programme
  pure (hashValue (evalState (foldM next newHash [1 .. programmes]) (newRng (fromIntegral i))))
