module Opcode (Opcode (..)) where

import Control.DeepSeq (NFData)
import GHC.Generics (Generic)

-- | The position is the number in the bytecode. The operands follow it.
data Opcode
  = -- | number
    Push
  | -- | slot
    Get
  | -- | slot
    Set
  | Load
  | Store
  | Add
  | Sub
  | Mul
  | Div
  | Rem
  | And
  | Or
  | Xor
  | Shl
  | Shr
  | Less
  | Equal
  | Not
  | -- | address
    Jump
  | -- | address
    JumpIfZero
  | -- | address, number of arguments
    Call
  | -- | number of variables besides the parameters
    Enter
  | Return
  deriving stock (Enum, Generic)

instance NFData Opcode
