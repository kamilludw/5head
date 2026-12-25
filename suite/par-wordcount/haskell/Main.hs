module Main (main) where

import Control.Concurrent.Async (forConcurrently)
import Control.Exception (evaluate)
import Control.Monad (replicateM)
import Control.Monad.State.Strict (State, evalState, get, runState)
import Data.ByteString (ByteString)
import Data.ByteString qualified as B
import Data.ByteString.Builder qualified as Builder
import Data.ByteString.Char8 qualified as BC
import Data.ByteString.Lazy qualified as LB
import Data.HashMap.Strict (HashMap)
import Data.HashMap.Strict qualified as HashMap
import Data.List (unfoldr)
import Data.Ord (Down (..), comparing)
import Data.Text.Encoding (decodeASCII)
import Data.Vector (Vector, (!))
import Data.Vector qualified as V
import Data.Vector.Algorithms.Intro qualified as Intro
import Data.Word (Word8)
import Lib

textBytes, threads, partBytes, vocabularySize, topSize :: Int
textBytes = 20_000_000
threads = 4
partBytes = 4_000_000
vocabularySize = 100_000
topSize = 1000

syllables :: Vector ByteString
syllables =
  V.fromList
    [ "ba", "con", "de", "el", "fi", "gra", "ho", "in", "ju", "ker", "lo", "men",
      "na", "or", "pla", "que", "ri", "sta", "tion", "un", "ver", "wi", "yo", "zen"
    ]

drawWord :: State Rng ByteString
drawWord = do
  count <- (1 +) <$> below 4
  B.concat <$> replicateM count ((syllables !) <$> below 24)

makeText :: State Rng ByteString
makeText = do
  vocabulary <- V.replicateM vocabularySize drawWord
  seed <- get
  pure (LB.toStrict (Builder.toLazyByteString (foldMap Builder.byteString (unfoldr (step vocabulary) (seed, 0, True)))))
  where
    step vocabulary (rng, written, startsSentence)
      | written >= textBytes = Nothing
      | otherwise = Just (piece, (next, written + B.length piece, endsSentence))
      where
        ((piece, endsSentence), next) = runState (drawStep vocabulary startsSentence) rng

-- | A word with what follows it, and whether that ends the sentence.
drawStep :: Vector ByteString -> Bool -> State Rng (ByteString, Bool)
drawStep vocabulary startsSentence = do
  word <- (\u -> vocabulary ! truncate (u * u * u * fromIntegral vocabularySize)) <$> float
  isCapital <- if startsSentence then pure True else (== 0) <$> below 20
  next <- below 16
  separator <- case next of
    0 -> pure ", "
    1 -> pure ". "
    2 -> pure "-"
    3 -> pure "\n"
    4 -> (\n -> " " <> BC.pack (show n) <> " ") <$> below 1000
    _ -> pure " "
  let written = if isCapital then B.map toUpper (B.take 1 word) <> B.drop 1 word else word
  pure (written <> separator, next == 1)

isLower, isUpper :: Word8 -> Bool
isLower byte = byte >= 97 && byte <= 122
isUpper byte = byte >= 65 && byte <= 90

toLower, toUpper :: Word8 -> Word8
toLower byte = if isUpper byte then byte + 32 else byte
toUpper byte = if isLower byte then byte - 32 else byte

-- | The first place from there on that is not inside a word.
findCut :: ByteString -> Int -> Int
findCut text at = at + B.length (B.takeWhile (isLower . toLower) (B.drop at text))

countWords :: ByteString -> HashMap ByteString Int
countWords part = foldl' (\counts word -> HashMap.insertWith (+) word 1 counts) HashMap.empty found
  where
    found = filter (not . B.null) (B.splitWith (not . isLower) (B.map toLower part))

main :: IO ()
main = do
  text <- prepared (evalState makeText (newRng 1))
  run $ \i -> do
    known <- opaque text
    let start = evalState (below (textBytes - threads * partBytes + 1)) (newRng (fromIntegral i))
        cut t = findCut known (start + t * partBytes)
    parts <- forConcurrently [0 .. threads - 1] $ \t ->
      evaluate (countWords (B.take (cut (t + 1) - cut t) (B.drop (cut t) known)))
    let totals = foldl' (HashMap.unionWith (+)) HashMap.empty parts
        ranked = V.modify (Intro.sortBy (comparing (\(word, count) -> (Down count, word)))) (V.fromList (HashMap.toList totals))
        counted = newHash `addInt` sum totals `addInt` V.length ranked
    pure (hashValue (V.foldl' (\hash (word, count) -> hash `addString` decodeASCII word `addInt` count) counted (V.take topSize ranked)))
