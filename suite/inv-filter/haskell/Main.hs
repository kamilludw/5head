module Main (main) where

import Control.Monad (replicateM)
import Control.Monad.State.Strict (State, evalState)
import Data.Bits (testBit)
import Data.HashMap.Strict (HashMap)
import Data.HashMap.Strict qualified as HashMap
import Data.List (sort)
import Data.Ord (Down (..), comparing)
import Data.Text (Text)
import Data.Vector (Vector, (!))
import Data.Vector qualified as V
import Data.Vector.Algorithms.Intro qualified as Intro
import Data.Word (Word32)
import Lib
import Lib.Pool

data Query = Query
  { country :: Text,
    venueA :: Text,
    venueB :: Text,
    category :: Int,
    maxFloor :: Int,
    minImpressions :: Int,
    tag :: Text,
    portrait :: Bool,
    page :: Int
  }

drawQuery :: State Rng Query
drawQuery = do
  country <- (countries !) <$> below 12
  venueA <- (venues !) <$> below 16
  venueB <- (venues !) <$> below 16
  category <- below 24
  maxFloor <- (500 +) <$> below 1500
  minImpressions <- below 100_000
  tag <- (allTags !) <$> below 32
  portrait <- (== 1) <$> below 2
  page <- below 5
  pure Query {country, venueA, venueB, category, maxFloor, minImpressions, tag, portrait, page}

matches :: Query -> Screen -> Bool
matches query s =
  s.country /= query.country
    && s.venue /= query.venueA
    && s.venue /= query.venueB
    && not (testBit s.blockedCategories query.category)
    && s.floorCents <= query.maxFloor
    && s.weeklyImpressions >= query.minImpressions
    && query.tag `notElem` s.tags
    && (not query.portrait || s.height > s.width)

countBy :: (Screen -> Text) -> Vector Screen -> HashMap Text Int
countBy key = V.foldl' (\counts s -> HashMap.insertWith (+) (key s) 1 counts) HashMap.empty

hashFacet :: Hash -> HashMap Text Int -> Hash
hashFacet hash facet = foldl' (\h (key, count) -> h `addString` key `addInt` count) hash (sort (HashMap.toList facet))

answer :: Vector Screen -> Hash -> Query -> Hash
answer pool hash query = foldl' (\h s -> addInt h s.id) faceted page
  where
    found = V.filter (matches query) pool
    facets = [countBy (.country) found, countBy (.venue) found, countBy (.city) found]
    faceted = foldl' hashFacet (hash `addInt` V.length found) facets
    sorted = V.modify (Intro.sortBy (comparing (\s -> (Down s.weeklyImpressions, s.id)))) found
    page = V.take 50 (V.drop (query.page * 50) sorted)

iteration :: Vector Screen -> Word32 -> Word32
iteration pool seed = hashValue (foldl' (answer pool) newHash queries)
  where
    queries = evalState (replicateM 10 drawQuery) (newRng seed)

main :: IO ()
main = do
  pool <- prepared (makePool 50_000 1)
  run $ \i -> do
    screens <- opaque pool
    pure (iteration screens (fromIntegral i))
