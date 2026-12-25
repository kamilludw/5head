module Programs (primes, fib, drawProgram) where

import Control.Monad (replicateM, zipWithM)
import Control.Monad.State.Strict (State)
import Data.Int (Int32)
import Data.Text (Text)
import Data.Vector (Vector, (!))
import Data.Vector qualified as V
import Language
import Lib
import Opcode qualified as Op

loops :: Int32
loops = 1500

variables, counters, helpers :: Vector Text
variables = V.fromList ["a", "b", "c", "d"]
counters = V.fromList ["i", "j"]
helpers = V.fromList ["first", "second"]

-- | How many primes are below @limit@, @limit - 1@, ...: @rounds@ limits.
primes :: [Function]
primes =
  [ Function
      { name = "primes",
        parameters = ["limit", "rounds"],
        body =
          [ Set "total" (Number 0),
            While
              (less (Number 0) (Variable "rounds"))
              [ increase "total" (Call "sieve" [Variable "limit"]),
                increase "limit" (Number (-1)),
                increase "rounds" (Number (-1))
              ],
            Return (Variable "total")
          ]
      },
    Function
      { name = "sieve",
        parameters = ["limit"],
        body =
          [ Set "n" (Number 0),
            While
              (less (Variable "n") (Variable "limit"))
              [Store (Variable "n") (Number 0), increase "n" (Number 1)],
            Set "count" (Number 0),
            Set "n" (Number 2),
            While
              (less (Variable "n") (Variable "limit"))
              [If (Not (Load (Variable "n"))) countAndMark [], increase "n" (Number 1)],
            Return (Variable "count")
          ]
      }
  ]
  where
    countAndMark =
      [ increase "count" (Number 1),
        Set "multiple" (Binary Op.Mul (Variable "n") (Variable "n")),
        While
          (less (Variable "multiple") (Variable "limit"))
          [Store (Variable "multiple") (Number 1), increase "multiple" (Variable "n")]
      ]

fib :: [Function]
fib =
  [ Function
      { name = "fib",
        parameters = ["n"],
        body =
          [ If (less (Variable "n") (Number 2)) [Return (Variable "n")] [],
            Return (Binary Op.Add (before 1) (before 2))
          ]
      }
  ]
  where
    before distance = Call "fib" [Binary Op.Sub (Variable "n") (Number distance)]

pick :: Vector a -> State Rng a
pick from = (from !) <$> below (V.length from)

-- | What an expression may contain.
data Scope = Scope {known :: Vector Text, calls :: Bool}

drawExpression :: Scope -> Int -> State Rng Expression
drawExpression scope depth = do
  isLeaf <- if depth == 0 then pure True else (== 0) <$> below 4
  if isLeaf then leaf else below 12 >>= node
  where
    leaf =
      below 3 >>= \case
        0 -> (\n -> Number (fromIntegral n - 1000)) <$> below 2000
        _ -> Variable <$> pick scope.known
    part = drawExpression scope (depth - 1)
    node = \case
      0 -> Load <$> part
      1 -> Not <$> part
      2 | scope.calls -> Call <$> pick helpers <*> replicateM 2 part
      _ -> Binary . toEnum . (fromEnum Op.Add +) <$> below 12 <*> part <*> part

drawStatements :: Int -> Vector Text -> Int -> State Rng [Statement]
drawStatements nesting around count = concat <$> replicateM count (drawStatement nesting around)

-- | Takes the counters of the loops around. A loop is two statements.
drawStatement :: Int -> Vector Text -> State Rng [Statement]
drawStatement nesting around =
  below 8 >>= \case
    0 -> do
      index <- expression 2
      value <- expression 2
      pure [Store index value]
    kind
      | (kind == 1 || kind == 2) && nesting < 2 -> do
          condition <- expression 2
          yes <- (1 +) <$> below 3 >>= drawStatements (nesting + 1) around
          no <- below 3 >>= drawStatements (nesting + 1) around
          pure [If condition yes no]
      | kind == 3 && nesting < 2 -> do
          let counter = counters ! nesting
          end <- (2 +) <$> below 5
          body <- (1 +) <$> below 3 >>= drawStatements (nesting + 1) (V.snoc around counter)
          pure
            [ Set counter (Number 0),
              While (less (Variable counter) (Number (fromIntegral end))) (body ++ [increase counter (Number 1)])
            ]
    _ -> do
      name <- pick variables
      value <- expression 3
      pure [Set name value]
  where
    expression = drawExpression Scope {known = variables <> around, calls = True}

drawHelper :: Text -> State Rng Function
drawHelper name = do
  condition <- expression 2
  early <- expression 3
  late <- expression 3
  pure Function {name, parameters, body = [If condition [Return early] [], Return late]}
  where
    parameters = ["x", "y"]
    expression = drawExpression Scope {known = V.fromList parameters, calls = False}

drawProgram :: State Rng [Function]
drawProgram = do
  drawnHelpers <- mapM drawHelper (V.toList helpers)
  start <- zipWithM drawStart [0 ..] (V.toList variables)
  count <- (4 +) <$> below 4
  repeated <- drawStatements 0 (V.singleton "n") count
  let loop = While (less (Variable "n") (Number loops)) (repeated ++ [increase "n" (Number 1)])
      body = start ++ [Set "n" (Number 0), loop, Return (Binary Op.Xor mixed (Load (Variable "a")))]
  pure (Function {name = "main", parameters = ["seed"], body} : drawnHelpers)
  where
    drawStart n name = Set name <$> drawExpression Scope {known = V.cons "seed" (V.take n variables), calls = True} 1
    mixed = V.foldl1' (Binary Op.Xor) (V.map Variable variables)
