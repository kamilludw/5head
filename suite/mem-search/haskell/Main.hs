module Main (main) where

import Control.Monad (foldM, replicateM)
import Control.Monad.State.Strict (State, evalState)
import Data.Char (isAsciiLower, isDigit)
import Data.HashMap.Strict (HashMap)
import Data.HashMap.Strict qualified as HashMap
import Data.HashSet qualified as HashSet
import Data.IORef (newIORef, readIORef, writeIORef)
import Data.IntMap.Strict (IntMap)
import Data.IntMap.Strict qualified as IntMap
import Data.List (nub)
import Data.Maybe (fromMaybe)
import Data.Ord (Down (..))
import Data.Set (Set)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as T
import Data.Vector (Vector, (!))
import Data.Vector qualified as V
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable (IOVector)
import Data.Vector.Unboxed.Mutable qualified as M
import Lib
import Lib.Math (ln)

wordCount, textCount, liveCount, replacements, queries, resultLimit :: Int
wordCount = 20_000
textCount = 30_000
liveCount = 20_000
replacements = 100
queries = 60
resultLimit = 10

k1, b :: Double
k1 = 1.2
b = 0.75

syllables, separators :: Vector Text
syllables =
  V.fromList
    [ "ba", "cor", "den", "el", "fi", "gra", "hu", "in", "jo", "kel", "li", "mon",
      "ne", "or", "pa", "qui", "ra", "sto", "ti", "ul", "ver", "wa", "xe", "zo"
    ]
separators = V.fromList (replicate 13 " " ++ [", ", ". ", "-"])

-- | The words of a text, in lower case.
tokens :: Text -> [Text]
tokens = filter (not . T.null) . T.split (\c -> not (isAsciiLower c || isDigit c)) . T.toLower

data Index = Index
  { documents :: Int,
    totalLength :: Int,
    -- | Per term the documents that contain it, with how often.
    postings :: HashMap Text (IntMap Int),
    lengths :: IntMap Int
  }

emptyIndex :: Index
emptyIndex = Index {documents = 0, totalLength = 0, postings = HashMap.empty, lengths = IntMap.empty}

-- | Copies the term, which is a slice of a text that the index would keep alive.
changePostings :: (IntMap Int -> IntMap Int) -> Text -> HashMap Text (IntMap Int) -> HashMap Text (IntMap Int)
changePostings change term = HashMap.alter (nonEmpty . change . fromMaybe IntMap.empty) (T.copy term)
  where
    nonEmpty list = if IntMap.null list then Nothing else Just list

addDocument :: Int -> Text -> Index -> Index
addDocument doc text index =
  Index
    { documents = index.documents + 1,
      totalLength = index.totalLength + size,
      postings = HashMap.foldlWithKey' (\postings term count -> changePostings (IntMap.insert doc count) term postings) index.postings counts,
      lengths = IntMap.insert doc size index.lengths
    }
  where
    counts = HashMap.fromListWith (+) (map (,1) (tokens text))
    size = sum counts

-- | The text must be what the document was added with.
removeDocument :: Int -> Text -> Index -> Index
removeDocument doc text index =
  Index
    { documents = index.documents - 1,
      totalLength = index.totalLength - index.lengths IntMap.! doc,
      postings = HashSet.foldl' (\postings term -> changePostings (IntMap.delete doc) term postings) index.postings (HashSet.fromList (tokens text)),
      lengths = IntMap.delete doc index.lengths
    }

-- | The best result is the least.
data Result = Result {score :: Down Double, doc :: Int}
  deriving stock (Eq, Ord)

search :: Index -> Text -> [Result]
search index query = Set.toAscList (IntMap.foldlWithKey' (\top doc score -> keepBest Result {score = Down score, doc} top) Set.empty scores)
  where
    scores = foldl' addTerm IntMap.empty (nub (tokens query))
    documents = fromIntegral index.documents
    average = fromIntegral index.totalLength / documents
    addTerm found term = case HashMap.lookup term index.postings of
      Nothing -> found
      Just list -> IntMap.foldlWithKey' addPosting found list
        where
          df = fromIntegral (IntMap.size list)
          idf = ln (1 + (documents - df + 0.5) / (df + 0.5))
          addPosting others doc n = IntMap.insertWith (+) doc (idf * (count * (k1 + 1)) / (count + norm)) others
            where
              count = fromIntegral n
              norm = k1 * (1 - b + b * fromIntegral (index.lengths IntMap.! doc) / average)

keepBest :: Result -> Set Result -> Set Result
keepBest result top
  | Set.size top < resultLimit = Set.insert result top
  | result < Set.findMax top = Set.insert result (Set.deleteMax top)
  | otherwise = top

drawWord :: State Rng Text
drawWord = do
  count <- (2 +) <$> below 3
  T.concat <$> replicateM count ((syllables !) <$> below 24)

drawText :: Vector Text -> Int -> State Rng Text
drawText vocabulary count = T.concat . concat <$> mapM drawPart [1 .. count]
  where
    drawPart n = do
      u <- float
      isCapital <- (== 0) <$> below 8
      let word = vocabulary ! truncate (u * u * u * fromIntegral wordCount)
          written = if isCapital then T.toUpper (T.take 1 word) <> T.drop 1 word else word
      if n == count then pure [written] else (\k -> [written, separators ! k]) <$> below 16

-- | Puts a new document in the place of a random one.
replaceOne :: Vector Text -> IOVector Int -> Index -> (Int, Int) -> IO Index
replaceOne texts live index (slot, new) = do
  old <- M.read live slot
  M.write live slot new
  pure $! addDocument new (textOf new) (removeDocument old (textOf old) index)
  where
    textOf doc = texts ! (doc `rem` textCount)

hashResults :: Hash -> [Result] -> Hash
hashResults hash results = foldl' (\h Result {score = Down score, doc} -> h `addInt` doc `addFloat` score) (hash `addInt` length results) results

-- | The slots of the documents to replace, and the queries.
drawRound :: Vector Text -> State Rng ([Int], [Text])
drawRound vocabulary = (,) <$> replicateM replacements (below liveCount) <*> replicateM queries (drawText vocabulary 3)

main :: IO ()
main = do
  vocabulary <- prepared (evalState (V.replicateM wordCount drawWord) (newRng 1))
  texts <- prepared (evalState (V.replicateM textCount (below 80 >>= drawText vocabulary . (20 +))) (newRng 2))
  live <- U.thaw (U.enumFromN 0 liveCount)
  current <- newIORef $! foldl' (\index doc -> addDocument doc (texts ! doc) index) emptyIndex [0 .. liveCount - 1]
  run $ \i -> do
    let (slots, asked) = evalState (drawRound vocabulary) (newRng (fromIntegral i + 10))
    old <- readIORef current
    index <- foldM (replaceOne texts live) old (zip slots [liveCount + i * replacements ..])
    writeIORef current index
    let found = foldl' (\hash query -> hashResults hash (search index query)) newHash asked
    pure (hashValue (found `addInt` HashMap.size index.postings `addInt` index.totalLength))
