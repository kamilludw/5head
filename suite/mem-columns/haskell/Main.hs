module Main (main) where

import Control.DeepSeq (NFData)
import Control.Monad (foldM, replicateM)
import Control.Monad.ST (ST)
import Control.Monad.State.Strict (State, evalState, get, put, runState)
import Data.HashMap.Strict (HashMap)
import Data.HashMap.Strict qualified as HashMap
import Data.Int (Int32)
import Data.List (sortOn)
import Data.Ord (Down (..))
import Data.Set (Set)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as T
import Data.Vector qualified as Boxed
import Data.Vector.Strict (Vector, (!))
import Data.Vector.Strict qualified as V
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable (MVector)
import Data.Vector.Unboxed.Mutable qualified as M
import Data.Word (Word16)
import GHC.Generics (Generic)
import Lib
import Lib.Pool

rowCount, screenCount, campaignCount, dayCount, queryCount, topSize, minGroupRows :: Int
rowCount = 500_000
screenCount = 20_000
campaignCount = 1500
dayCount = 90
queryCount = 10
topSize = 10
minGroupRows = 5

seasons, products, themes :: Vector Text
seasons = V.fromList ["spring", "summer", "autumn", "winter"]
products = V.fromList ["coffee", "shoes", "phone", "car", "bank", "travel", "juice", "games", "books", "music", "pizza", "garden"]
themes = seasons <> products

lengthsInSeconds :: U.Vector Int32
lengthsInSeconds = U.fromList [5, 10, 15, 20, 30]

type Column = U.Vector Int32

data TextColumn = TextColumn
  { -- | The distinct values; a code is a place in this list.
    values :: Vector Text,
    codes :: U.Vector Word16
  }
  deriving stock (Generic)

data Plays = Plays
  { day :: Column,
    hour :: Column,
    seconds :: Column,
    impressions :: Column,
    cents :: Column,
    country :: TextColumn,
    city :: TextColumn,
    venue :: TextColumn,
    format :: TextColumn,
    campaign :: TextColumn,
    advertiser :: TextColumn
  }
  deriving stock (Generic)

instance NFData TextColumn

instance NFData Plays

-- | A column of texts that are given by row.
makeTextColumn :: (Int -> Text) -> TextColumn
makeTextColumn textOf = TextColumn {values = V.fromList (map fst (sortOn snd (HashMap.toList known))), codes}
  where
    (codes, known) = runState (U.generateM rowCount (encode . textOf)) HashMap.empty
    encode :: Text -> State (HashMap Text Word16) Word16
    encode text = do
      seen <- get
      case HashMap.lookup text seen of
        Just code -> pure code
        Nothing -> do
          let code = fromIntegral (HashMap.size seen)
          put (HashMap.insert text code seen)
          pure code

-- | The names of a campaign and its advertiser.
drawCampaign :: Int -> State Rng (Text, Text)
drawCampaign number = do
  season <- (seasons !) <$> below 4
  product' <- (products !) <$> below 12
  advertiser <- below 200
  pure (T.unwords [season, product', T.show number], "advertiser " <> T.show advertiser)

makePlays :: Plays
makePlays =
  Plays
    { day = U.generate rowCount (\row -> fromIntegral (row * dayCount `quot` rowCount)),
      hour,
      seconds,
      impressions,
      cents,
      country = ofScreen (.country),
      city = ofScreen (.city),
      venue = ofScreen (.venue),
      format = ofScreen (\screen -> T.show screen.width <> "x" <> T.show screen.height),
      campaign = ofCampaign fst,
      advertiser = ofCampaign snd
    }
  where
    pool = makePool screenCount 5
    campaigns = evalState (V.generateM campaignCount drawCampaign) (newRng 6)
    (screens, booked, hour, seconds, impressions, cents) = U.unzip6 (evalState (U.replicateM rowCount drawPlay) (newRng 7))
    ofScreen field = makeTextColumn (\row -> field (pool `at` (screens U.! row)))
    ofCampaign field = makeTextColumn (\row -> field (campaigns ! (booked U.! row)))
    at = (Boxed.!)
    drawPlay = do
      place <- (\u -> truncate (u * u * fromIntegral screenCount)) <$> float
      booking <- (\v -> truncate (v * v * fromIntegral campaignCount)) <$> float
      let screen = pool `at` place
      hourShown <- (screen.openHour +) <$> below (screen.closeHour - screen.openHour)
      duration <- (lengthsInSeconds U.!) <$> below 5
      seen <- (\n -> 1 + screen.weeklyImpressions * (50 + n) `quot` 10_000) <$> below 100
      paid <- (\n -> 1 + screen.floorCents * (100 + n) `quot` 1000) <$> below 200
      pure (place :: Int, booking :: Int, fromIntegral hourShown, duration, fromIntegral seen, fromIntegral paid)

-- | Which rows to keep.
data Filter
  = -- | Both ends are included.
    Range Column Int32 Int32
  | OneOf TextColumn [Text]
  | Contains TextColumn Text

data Ranking = ByTotal | ByAverage | ByRows
  deriving stock (Enum)

data Query = Query {filters :: [Filter], groupBy :: (TextColumn, TextColumn), measure :: Column, ranking :: Ranking}

drawQuery :: Plays -> State Rng Query
drawQuery plays = do
  hours <- drawRange plays.hour 16 4 8
  days <- drawRange plays.day 60 14 28
  text <- below 2 >>= drawText
  first <- below 3
  a <- below 6
  b <- (\n -> (a + 1 + n) `rem` 6) <$> below 5
  measure <- ([plays.cents, plays.impressions, plays.seconds] !!) <$> below 3
  ranking <- toEnum <$> below 3
  pure Query {filters = take 3 (drop first (cycle [hours, days, text])), groupBy = (textColumns !! a, textColumns !! b), measure, ranking}
  where
    textColumns = [plays.country, plays.city, plays.venue, plays.format, plays.campaign, plays.advertiser]
    drawRange column starts shortest lengths = do
      from <- below starts
      more <- below lengths
      pure (Range column (fromIntegral from) (fromIntegral (from + shortest + more)))
    drawText :: Int -> State Rng Filter
    drawText 0 = do
      count <- (3 +) <$> below 4
      OneOf plays.country <$> replicateM count ((countries Boxed.!) <$> below 12)
    drawText _ = Contains plays.campaign . (themes !) <$> below 16

-- | The numbers of the rows that every filter keeps, in order.
select :: [Filter] -> Column
select filters = U.create (U.thaw (U.enumFromN 0 rowCount) >>= \rows -> foldM narrow rows filters)

-- | Moves the rows that match to the front and returns that part.
narrow :: MVector s Int32 -> Filter -> ST s (MVector s Int32)
narrow rows = \case
  Range column low high -> retain (\row -> let value = column U.! row in value >= low && value <= high) rows
  OneOf column wanted -> retainText column (`elem` wanted) rows
  Contains column text -> retainText column (text `T.isInfixOf`) rows

retainText :: TextColumn -> (Text -> Bool) -> MVector s Int32 -> ST s (MVector s Int32)
retainText column isMatch = retain (\row -> matches U.! fromIntegral (column.codes U.! row))
  where
    matches = V.convert (V.map isMatch column.values) :: U.Vector Bool

retain :: (Int -> Bool) -> MVector s Int32 -> ST s (MVector s Int32)
retain isKept rows = do
  count <- M.foldM' keep 0 rows
  pure (M.take count rows)
  where
    keep count row
      | isKept (fromIntegral row) = (count + 1) <$ M.write rows count row
      | otherwise = pure count

-- | The least is the best: the highest value, then the lowest number.
data Group = Group {value :: Down Double, number :: Int, rows :: Int, total :: Int, average :: Double}
  deriving stock (Eq, Ord)

data Best = Best {groups :: Int, top :: Set Group}

-- | The number of groups that have rows, and the best of them.
rank :: Ranking -> U.Vector (Int, Int) -> Best
rank ranking = U.ifoldl' addGroup Best {groups = 0, top = Set.empty}
  where
    addGroup best number (rows, total)
      | rows == 0 = best
      | rows < minGroupRows = Best {groups = best.groups + 1, top = best.top}
      | otherwise = Best {groups = best.groups + 1, top = keepBest Group {value = Down value, number, rows, total, average} best.top}
      where
        average = fromIntegral total / fromIntegral rows
        value = case ranking of
          ByTotal -> fromIntegral total
          ByAverage -> average
          ByRows -> fromIntegral rows

keepBest :: Group -> Set Group -> Set Group
keepBest group top
  | Set.size top < topSize = Set.insert group top
  | group < Set.findMax top = Set.insert group (Set.deleteMax top)
  | otherwise = top

answer :: Hash -> Query -> Hash
answer hash Query {filters, groupBy = (a, b), measure, ranking} = foldl' hashGroup (hash `addInt` U.length selected `addInt` best.groups) best.top
  where
    selected = select filters
    sizeB = V.length b.values
    groupOf row = fromIntegral (a.codes U.! row) * sizeB + fromIntegral (b.codes U.! row)
    sums =
      U.accumulate
        (\(rows, total) n -> (rows + 1, total + fromIntegral n))
        (U.replicate (V.length a.values * sizeB) (0, 0))
        (U.map (\row -> (groupOf (fromIntegral row), measure U.! fromIntegral row)) selected)
    best = rank ranking sums
    hashGroup h group =
      h
        `addString` (a.values ! (group.number `quot` sizeB))
        `addString` (b.values ! (group.number `rem` sizeB))
        `addInt` group.rows
        `addInt` group.total
        `addFloat` group.average

main :: IO ()
main = do
  plays <- prepared makePlays
  run $ \i -> do
    known <- opaque plays
    pure (hashValue (foldl' answer newHash (evalState (replicateM queryCount (drawQuery known)) (newRng (fromIntegral i)))))
