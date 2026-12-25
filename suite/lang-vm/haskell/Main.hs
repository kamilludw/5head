module Main (main) where

import Compiler (compile)
import Control.Monad (replicateM, zipWithM_)
import Control.Monad.ST (runST)
import Control.Monad.State.Strict (State, evalState)
import Data.Bits (shiftL, shiftR, xor, (.&.), (.|.))
import Data.Int (Int32)
import Data.Vector.Unboxed (Vector, (!))
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable qualified as M
import Language (Function)
import Lib
import Opcode qualified as Op
import Programs (drawProgram, fib, primes)

generated, memoryWords, stackWords, maxOpenCalls :: Int
generated = 20
memoryWords = 1024
stackWords = 4096
maxOpenCalls = 512

data Outcome = Outcome {result :: Int32, steps :: Int}

execute :: Vector Int32 -> [Int32] -> Outcome
execute code args = runST $ do
  memory <- M.replicate memoryWords 0
  stack <- M.replicate stackWords 0
  -- Program counter and frame of every open call.
  calls <- M.replicate maxOpenCalls (0, 0)
  zipWithM_ (M.write stack) [0 ..] args
  let go !steps !pc !top !frame !depth = case toEnum (word pc) of
        Op.Push -> M.write stack top (code ! (pc + 1)) >> next 2 (top + 1)
        Op.Get -> M.read stack (frame + operand) >>= M.write stack top >> next 2 (top + 1)
        Op.Set -> M.read stack (top - 1) >>= M.write stack (frame + operand) >> next 2 (top - 1)
        Op.Load -> do
          index <- M.read stack (top - 1)
          M.read memory (address index) >>= M.write stack (top - 1)
          next 1 top
        Op.Store -> do
          index <- M.read stack (top - 2)
          M.read stack (top - 1) >>= M.write memory (address index)
          next 1 (top - 2)
        Op.Add -> binary (+)
        Op.Sub -> binary (-)
        Op.Mul -> binary (*)
        Op.Div -> binary divide
        Op.Rem -> binary (\left right -> if right == 0 then 0 else left `rem` right)
        Op.And -> binary (.&.)
        Op.Or -> binary (.|.)
        Op.Xor -> binary xor
        Op.Shl -> binary (\left right -> left `shiftL` fromIntegral (right .&. 31))
        Op.Shr -> binary (\left right -> left `shiftR` fromIntegral (right .&. 31))
        Op.Less -> binary (\left right -> truth (left < right))
        Op.Equal -> binary (\left right -> truth (left == right))
        Op.Not -> M.modify stack (truth . (== 0)) (top - 1) >> next 1 top
        Op.Jump -> go (steps + 1) operand top frame depth
        Op.JumpIfZero -> do
          condition <- M.read stack (top - 1)
          if condition == 0 then go (steps + 1) operand (top - 1) frame depth else next 2 (top - 1)
        Op.Call -> do
          M.write calls depth (pc + 3, frame)
          go (steps + 1) operand top (top - word (pc + 2)) (depth + 1)
        Op.Enter -> M.set (M.slice top operand stack) 0 >> next 2 (top + operand)
        Op.Return -> do
          result <- M.read stack (top - 1)
          if depth == 0
            then pure (Outcome result (steps + 1))
            else do
              M.write stack frame result
              (caller, callerFrame) <- M.read calls (depth - 1)
              go (steps + 1) caller (frame + 1) callerFrame (depth - 1)
        where
          operand = word (pc + 1)
          next size newTop = go (steps + 1) (pc + size) newTop frame depth
          binary operation = do
            left <- M.read stack (top - 2)
            right <- M.read stack (top - 1)
            M.write stack (top - 2) (operation left right)
            next 1 (top - 1)
  go 0 0 (length args) 0 0
  where
    word at = fromIntegral (code ! at) :: Int
    address index = fromIntegral index .&. (memoryWords - 1)

truth :: Bool -> Int32
truth condition = if condition then 1 else 0

-- | 'quot' fails for the least number and -1, where the language wraps.
divide :: Int32 -> Int32 -> Int32
divide _ 0 = 0
divide left (-1) = negate left
divide left right = left `quot` right

compileAndRun :: Hash -> ([Function], [Int]) -> Hash
compileAndRun hash (program, args) = foldl' addInt hashed [U.length code, fromIntegral outcome.result, outcome.steps]
  where
    code = compile program
    outcome = execute code (map fromIntegral args)
    hashed = U.foldl' (\h word -> addInt h (fromIntegral word)) hash code

drawRuns :: [Function] -> [Function] -> State Rng [([Function], [Int])]
drawRuns primesProgram fibProgram = do
  limit <- (1000 +) <$> below 25
  n <- (20 +) <$> below 3
  others <- replicateM generated $ do
    program <- drawProgram
    arg <- below 1_000_000
    pure (program, [arg])
  pure ((primesProgram, [limit, 50]) : (fibProgram, [n]) : others)

main :: IO ()
main = do
  setup <- prepared (primes, fib)
  run $ \i -> do
    (primesProgram, fibProgram) <- opaque setup
    let runs = evalState (drawRuns primesProgram fibProgram) (newRng (fromIntegral i))
    pure (hashValue (foldl' compileAndRun newHash runs))
