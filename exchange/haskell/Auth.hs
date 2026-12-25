module Auth (signToken, verifyToken, parseId, parseDigits) where

import Control.Monad (guard)
import Crypto.Hash.SHA256 (hmac)
import Data.Bits (xor, (.|.))
import Data.ByteString (ByteString)
import Data.ByteString qualified as B
import Data.ByteString.Base16 qualified as Base16
import Data.ByteString.Char8 qualified as BC
import Data.Char (isDigit)

signToken :: ByteString -> Int -> ByteString
signToken secret userId = name <> "." <> Base16.encode (hmac secret name)
  where
    name = BC.pack (show userId)

-- | The user id in a valid Authorization header.
verifyToken :: ByteString -> ByteString -> Maybe Int
verifyToken secret header = do
  token <- B.stripPrefix "Bearer " header
  let name = BC.takeWhile (/= '.') token
  userId <- if name == "0" then Just 0 else parseId name
  guard (sameBytes token (signToken secret userId))
  pure userId

-- | Takes equally long wherever the first difference is, so that nobody can guess a signature byte by byte.
sameBytes :: ByteString -> ByteString -> Bool
sameBytes a b = B.length a == B.length b && B.foldl' (.|.) 0 (B.packZipWith xor a b) == 0

-- | Accepts @[1-9][0-9]{0,8}@.
parseId :: ByteString -> Maybe Int
parseId s = guard (BC.take 1 s /= "0") >> parseDigits s

-- | Accepts @[0-9]{1,9}@.
parseDigits :: ByteString -> Maybe Int
parseDigits s = do
  guard (B.length s <= 9 && BC.all isDigit s)
  fst <$> BC.readInt s
