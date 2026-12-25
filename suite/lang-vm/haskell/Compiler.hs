module Compiler (compile) where

import Control.Monad.State.Strict (State, execState, gets, modify')
import Data.HashMap.Strict (HashMap)
import Data.HashMap.Strict qualified as HashMap
import Data.Int (Int32)
import Data.Text (Text)
import Data.Vector.Unboxed (Vector, (//))
import Data.Vector.Unboxed qualified as U
import Language
import Opcode (Opcode)
import Opcode qualified as Op

data Output = Output
  { size :: Int,
    -- | The last word first.
    code :: [Int32],
    -- | Words that were not known yet when their place was passed.
    patches :: [(Int, Int32)],
    -- | Operands that wait for the address of a function.
    calls :: [(Int, Text)],
    addresses :: HashMap Text Int32,
    slots :: HashMap Text Int32
  }

type Compiler = State Output

compile :: [Function] -> Vector Int32
compile program = U.fromListN output.size (reverse output.code) // (output.patches ++ map address output.calls)
  where
    output = execState (mapM_ addFunction program) (Output 0 [] [] [] HashMap.empty HashMap.empty)
    address (at, target) = (at, output.addresses HashMap.! target)

emit :: Opcode -> [Int32] -> Compiler ()
emit opcode operands = modify' $ \output ->
  output
    { size = output.size + 1 + length operands,
      code = foldl' (flip (:)) output.code (fromIntegral (fromEnum opcode) : operands)
    }

patch :: Int -> Int32 -> Compiler ()
patch at word = modify' $ \output -> output {patches = (at, word) : output.patches}

here :: Compiler Int32
here = gets (fromIntegral . (.size))

-- | Returns where the address belongs; 'land' fills it in.
emitJump :: Opcode -> Compiler Int
emitJump opcode = do
  emit opcode [0]
  gets (\output -> output.size - 1)

land :: Int -> Compiler ()
land at = here >>= patch at

addFunction :: Function -> Compiler ()
addFunction function = do
  start <- here
  modify' $ \output ->
    output
      { addresses = HashMap.insert function.name start output.addresses,
        slots = HashMap.fromList (zip function.parameters [0 ..])
      }
  emit Op.Enter [0]
  mapM_ addStatement function.body
  emit Op.Push [0]
  emit Op.Return []
  known <- gets (HashMap.size . (.slots))
  patch (fromIntegral start + 1) (fromIntegral (known - length function.parameters))

-- | The slot of the variable, a new one if it has none.
slotOf :: Text -> Compiler Int32
slotOf name = do
  slots <- gets (.slots)
  case HashMap.lookup name slots of
    Just slot -> pure slot
    Nothing -> do
      let slot = fromIntegral (HashMap.size slots)
      modify' $ \output -> output {slots = HashMap.insert name slot slots}
      pure slot

addStatement :: Statement -> Compiler ()
addStatement = \case
  Set name value -> do
    addExpression value
    slot <- slotOf name
    emit Op.Set [slot]
  Store index value -> do
    addExpression index
    addExpression value
    emit Op.Store []
  If condition yes no -> do
    addExpression condition
    toNo <- emitJump Op.JumpIfZero
    mapM_ addStatement yes
    if null no
      then land toNo
      else do
        toEnd <- emitJump Op.Jump
        land toNo
        mapM_ addStatement no
        land toEnd
  While condition body -> do
    start <- here
    addExpression condition
    toEnd <- emitJump Op.JumpIfZero
    mapM_ addStatement body
    emit Op.Jump [start]
    land toEnd
  Return value -> do
    addExpression value
    emit Op.Return []

addExpression :: Expression -> Compiler ()
addExpression = \case
  Number value -> emit Op.Push [value]
  Variable name -> do
    slot <- gets ((HashMap.! name) . (.slots))
    emit Op.Get [slot]
  Load index -> do
    addExpression index
    emit Op.Load []
  Not operand -> do
    addExpression operand
    emit Op.Not []
  Call target args -> do
    mapM_ addExpression args
    modify' $ \output -> output {calls = (output.size + 1, target) : output.calls}
    emit Op.Call [0, fromIntegral (length args)]
  Binary operation left right -> do
    addExpression left
    addExpression right
    emit operation []
