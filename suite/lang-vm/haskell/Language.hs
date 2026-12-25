module Language (Expression (..), Statement (..), Function (..), less, increase) where

import Control.DeepSeq (NFData)
import Data.Int (Int32)
import Data.Text (Text)
import GHC.Generics (Generic)
import Opcode (Opcode)
import Opcode qualified as Op

data Expression
  = Number Int32
  | Variable Text
  | Load Expression
  | Not Expression
  | Call Text [Expression]
  | -- | The opcode is one from 'Op.Add' to 'Op.Equal'.
    Binary Opcode Expression Expression
  deriving stock (Generic)

data Statement
  = Set Text Expression
  | -- | Index and value.
    Store Expression Expression
  | If Expression [Statement] [Statement]
  | While Expression [Statement]
  | Return Expression
  deriving stock (Generic)

data Function = Function {name :: Text, parameters :: [Text], body :: [Statement]}
  deriving stock (Generic)

instance NFData Expression

instance NFData Statement

instance NFData Function

less :: Expression -> Expression -> Expression
less = Binary Op.Less

-- | Adds the value to the variable.
increase :: Text -> Expression -> Statement
increase name value = Set name (Binary Op.Add (Variable name) value)
