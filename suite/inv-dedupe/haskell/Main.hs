module Main (main) where

import Control.DeepSeq (NFData)
import Control.Monad (foldM, forM_, replicateM)
import Control.Monad.ST (ST, runST)
import Control.Monad.State.Strict (State, evalState, evalStateT, lift, runState)
import Data.ByteString qualified as B
import Data.Char (isAsciiLower, isDigit)
import Data.IntMap.Strict (IntMap)
import Data.IntMap.Strict qualified as IntMap
import Data.Sequence (Seq)
import Data.Sequence qualified as Seq
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as T
import Data.Vector (Vector, (!), (!?))
import Data.Vector qualified as V
import Data.Vector.Algorithms.Intro qualified as Intro
import Data.Vector.Mutable qualified as VM
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable (MVector)
import Data.Vector.Unboxed.Mutable qualified as M
import Data.Word (Word32)
import GHC.Generics (Generic)
import Lib
import Lib.Math (cos)
import Lib.Pool
import Prelude hiding (cos)

entriesPerIteration, columns :: Int
entriesPerIteration = 20_000
columns = 16_000

minLat, minLon, cellDegrees, maxMetres, metresPerDegree, radian :: Double
minLat = 36
minLon = -10
cellDegrees = 0.0025
maxMetres = 100
metresPerDegree = 111_195
radian = 0.017453292519943295

-- --- The feed

data Entry = Entry {id :: Int, name :: Text, lat :: Double, lon :: Double}
  deriving stock (Generic)

instance NFData Entry

shortForms, accents :: Vector (Text, Text)
shortForms =
  V.fromList
    [ ("Street", "St."),
      ("Street", "Str"),
      ("Station", "Stn"),
      ("Market", "Mkt"),
      ("Bridge", "Brg"),
      ("Castle", "Cstl")
    ]
accents = V.fromList [("a", "å"), ("o", "ø"), ("e", "é"), ("u", "ü")]

replaceFirst :: (Text, Text) -> Text -> Text
replaceFirst (long, short) name
  | T.null found = name
  | otherwise = before <> short <> T.drop (T.length long) found
  where
    (before, found) = T.breakOn long name

layOut :: Screen -> Text -> Int -> Text
layOut screen name = \case
  0 -> T.concat [screen.venue, " ", name, " (", screen.city, ")"]
  1 -> T.concat [name, ", ", screen.city, " - ", screen.venue]
  _ -> T.concat ["The ", screen.venue, " screen, ", name, ", ", screen.city]

messyName :: Screen -> State Rng Text
messyName screen = do
  shortened <- (\n -> replaceFirst (shortForms ! n) screen.name) <$> below 6
  laidOut <- layOut screen shortened <$> below 3
  accent <- (accents !?) <$> below 8
  let spelt = maybe laidOut (\(letter, accented) -> T.replace letter accented laidOut) accent
  letterCase <- below 4
  let name = case letterCase of
        0 -> T.toUpper spelt
        1 -> T.toLower spelt
        _ -> spelt
  typo <- below 4
  at <- below (T.length name - 1)
  let (before, rest) = T.splitAt at name
  pure $ case typo of
    0 -> T.concat [before, T.take 1 (T.drop 1 rest), T.take 1 rest, T.drop 2 rest]
    1 -> before <> T.drop 1 rest
    _ -> name

-- | Without its number.
drawCopy :: Screen -> State Rng Entry
drawCopy screen = do
  name <- messyName screen
  lat <- (\u -> screen.lat + (u - 0.5) * 0.0012) <$> float
  lon <- (\u -> screen.lon + (u - 0.5) * 0.0012) <$> float
  pure Entry {id = 0, name, lat, lon}

drawEntries :: Screen -> State Rng [Entry]
drawEntries screen = do
  isRepeated <- (== 0) <$> below 3
  count <- if isRepeated then (1 +) <$> below 3 else pure 0
  (original :) <$> replicateM count (drawCopy screen)
  where
    name = T.concat [screen.name, ", ", screen.city, " ", screen.venue]
    original = Entry {id = 0, name, lat = screen.lat, lon = screen.lon}

makeFeed :: Vector Entry
makeFeed = V.imap (\n Entry {name, lat, lon} -> Entry {id = n + 1, name, lat, lon}) (V.modify shuffle entries)
  where
    (entries, rng) = runState (V.concatMap V.fromList <$> V.mapM drawEntries (makePool 20_000 4)) (newRng 55)
    shuffle items = flip evalStateT rng $ forM_ [VM.length items - 1, VM.length items - 2 .. 1] $ \n -> do
      other <- below (n + 1)
      lift (VM.swap items n other)

-- --- Names

-- | Of a lower-case character: a letter, a digit or a space.
plain :: Char -> Char
plain char
  | isAsciiLower char || isDigit char = char
  | T.elem char "áàäå" = 'a'
  | T.elem char "éèë" = 'e'
  | T.elem char "óöø" = 'o'
  | T.elem char "úü" = 'u'
  | otherwise = ' '

isNoise :: Text -> Bool
isNoise word = word == "the" || word == "screen" || word == "digital"

spellOut :: Text -> Text
spellOut = \case
  "st" -> "street"
  "str" -> "street"
  "stn" -> "station"
  "mkt" -> "market"
  "brg" -> "bridge"
  "cstl" -> "castle"
  word -> word

normalise :: Text -> Text
normalise = T.unwords . map spellOut . filter (not . isNoise) . T.words . T.map plain . T.toLower

-- | Sorted, without repeats.
trigramsOf :: Text -> U.Vector Int
trigramsOf name = U.uniq (U.modify Intro.sort (U.generate (B.length padded - 2) trigramAt))
  where
    padded = T.encodeUtf8 (T.concat [" ", name, " "])
    trigramAt n = (digitAt n * 37 + digitAt (n + 1)) * 37 + digitAt (n + 2)
    digitAt n
      | byte == 32 = 0
      | byte >= 97 = byte - 97 + 1
      | otherwise = byte - 48 + 27
      where
        byte = fromIntegral (B.index padded n)

-- | Shared over all, of two sorted lists.
similarity :: U.Vector Int -> U.Vector Int -> Double
similarity a b = go 0 0 0
  where
    go :: Int -> Int -> Int -> Double
    go i j shared
      | i == U.length a || j == U.length b = fromIntegral shared / fromIntegral (U.length a + U.length b - shared)
      | otherwise = case compare (a U.! i) (b U.! j) of
          LT -> go (i + 1) j shared
          GT -> go i (j + 1) shared
          EQ -> go (i + 1) (j + 1) (shared + 1)

-- --- Linking

-- | An entry made ready for comparison.
data Listing = Listing
  { id :: Int,
    name :: Text,
    trigrams :: U.Vector Int,
    lat :: Double,
    lon :: Double,
    cosLat :: Double
  }

toListing :: Entry -> Listing
toListing Entry {id = number, name = messy, lat, lon} =
  Listing {id = number, name, trigrams = trigramsOf name, lat, lon, cosLat = cos (lat * radian)}
  where
    name = normalise messy

isNear :: Listing -> Listing -> Bool
isNear a b = dx * dx + dy * dy <= maxMetres * maxMetres
  where
    dy = (a.lat - b.lat) * metresPerDegree
    dx = (a.lon - b.lon) * metresPerDegree * a.cosLat

-- | Union-find: every member's parent. The root of a cluster is its earliest member.
type Clusters s = MVector s Int

rootOf :: Clusters s -> Int -> ST s Int
rootOf parents member = do
  parent <- M.read parents member
  if parent == member
    then pure member
    else do
      grandparent <- M.read parents parent
      M.write parents member grandparent
      rootOf parents grandparent

join :: Clusters s -> Int -> Int -> ST s ()
join parents a b = do
  rootA <- rootOf parents a
  rootB <- rootOf parents b
  M.write parents (max rootA rootB) (min rootA rootB)

data Links = Links {compared :: Int, matched :: Int, totalSimilarity :: Double}

-- | The entries so far, by grid cell.
data Progress = Progress {cells :: IntMap (Seq Int), links :: Links}

-- | Also returns the root of every listing's cluster.
link :: Vector Listing -> Double -> (Links, U.Vector Int)
link listings threshold = runST $ do
  parents <- U.thaw (U.enumFromN 0 (V.length listings))
  done <- V.ifoldM' (place listings threshold parents) nothing listings
  roots <- U.generateM (V.length listings) (rootOf parents)
  pure (done.links, roots)
  where
    nothing = Progress {cells = IntMap.empty, links = Links {compared = 0, matched = 0, totalSimilarity = 0}}

-- | Links a listing to the earlier ones around it, then adds it to its cell.
place :: Vector Listing -> Double -> Clusters s -> Progress -> Int -> Listing -> ST s Progress
place listings threshold parents Progress {cells, links} n listing = do
  more <- foldM compareCell links [cellAt r c | r <- [row - 1 .. row + 1], c <- [column - 1 .. column + 1]]
  pure Progress {cells = IntMap.insertWith (flip (<>)) (cellAt row column) (Seq.singleton n) cells, links = more}
  where
    row = floor ((listing.lat - minLat) / cellDegrees)
    column = floor ((listing.lon - minLon) / cellDegrees)
    cellAt r c = r * columns + c
    compareCell found cell = maybe (pure found) (foldM compareWith found) (IntMap.lookup cell cells)
    compareWith found earlier
      | not (isNear listing other) = pure found
      | score < threshold = pure found {compared}
      | otherwise = do
          join parents n earlier
          pure Links {compared, matched = found.matched + 1, totalSimilarity = found.totalSimilarity + score}
      where
        compared = found.compared + 1
        other = listings ! earlier
        score = similarity listing.trigrams other.trigrams

-- | Per root, the entry with the longest name, the first of equals.
survivorsOf :: Vector Listing -> U.Vector Int -> U.Vector Int
survivorsOf listings roots = U.create $ do
  survivors <- U.thaw (U.enumFromN 0 (U.length roots))
  U.iforM_ roots $ \n root -> do
    longest <- M.read survivors root
    if lengthOf n > lengthOf longest then M.write survivors root n else pure ()
  pure survivors
  where
    lengthOf n = T.length (listings ! n).name

hashClusters :: Hash -> Vector Listing -> U.Vector Int -> Hash
hashClusters hash listings roots = U.ifoldl' hashCluster hash sizes
  where
    sizes = U.accumulate (+) (U.replicate (U.length roots) 0) (U.map (,1) roots)
    survivors = survivorsOf listings roots
    hashCluster h root size
      | size < 2 = h
      | otherwise = foldl' addInt h [(listings ! root).id, size, survivor.id] `addString` survivor.name
      where
        survivor = listings ! (survivors U.! root)

iteration :: Vector Entry -> Word32 -> Word32
iteration feed seed = hashValue (hashClusters summed listings roots)
  where
    (first, threshold) = flip evalState (newRng seed) $ do
      start <- below (V.length feed - entriesPerIteration)
      (\u -> (start, 0.55 + u * 0.25)) <$> float
    listings = V.map toListing (V.slice first entriesPerIteration feed)
    (links, roots) = link listings threshold
    summed = newHash `addInt` links.compared `addInt` links.matched `addFloat` links.totalSimilarity

main :: IO ()
main = do
  feed <- prepared makeFeed
  run $ \i -> do
    everything <- opaque feed
    pure (iteration everything (fromIntegral i))
