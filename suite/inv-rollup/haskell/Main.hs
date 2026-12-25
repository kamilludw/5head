module Main (main) where

import Control.DeepSeq (NFData)
import Control.Monad (forM)
import Control.Monad.State.Strict (State, evalState)
import Data.Bits (testBit)
import Data.HashMap.Strict (HashMap)
import Data.HashMap.Strict qualified as HashMap
import Data.List (sortBy)
import Data.Ord (Down (..), comparing)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Vector (Vector)
import Data.Vector qualified as V
import Data.Vector.Unboxed qualified as U
import Data.Word (Word32)
import GHC.Generics (Generic)
import Lib
import Lib.Pool (Screen (..), hourlyImpressions, makePool)

blocks :: [Text]
blocks = ["00-04", "04-08", "08-12", "12-16", "16-20", "20-24"]

blockHours :: Int
blockHours = 4

-- | One screen in one block of hours.
data Cell = Cell
  { country :: Text,
    venue :: Text,
    size :: Text,
    block :: Text,
    floorCents :: Int,
    impressions :: Int
  }
  deriving stock (Generic)

instance NFData Cell

toCells :: Screen -> [Cell]
toCells screen =
  [ Cell
      { country = screen.country,
        venue = screen.venue,
        size = T.show screen.width <> "x" <> T.show screen.height,
        block,
        floorCents = screen.floorCents,
        impressions
      }
  | (block, impressions) <- zip blocks (U.toList totals),
    impressions > 0
  ]
  where
    totals = U.accumulate (+) (U.replicate (length blocks) 0) (U.imap inBlock (hourlyImpressions screen))
    inBlock hour expected = (hour `rem` 24 `quot` blockHours, expected)

data Sale = Sale {cell :: Cell, sold :: Int, revenueCents :: Int}

sell :: Vector Cell -> State Rng [Sale]
sell cells = do
  maxFloor <- (800 +) <$> below 1200
  busy <- (20 +) <$> below 60
  forM (filter (\cell -> cell.floorCents <= maxFloor) (V.toList cells)) $ \cell -> do
    share <- (\n -> min (busy + n) 100) <$> below 41
    let sold = cell.impressions * share `quot` 100
    pure $! Sale {cell, sold, revenueCents = sold * cell.floorCents `quot` 1000}

data Group = Group
  { cells :: Int,
    impressions :: Int,
    sold :: Int,
    revenueCents :: Int,
    highestFloor :: Int
  }

instance Semigroup Group where
  a <> b =
    Group
      { cells = a.cells + b.cells,
        impressions = a.impressions + b.impressions,
        sold = a.sold + b.sold,
        revenueCents = a.revenueCents + b.revenueCents,
        highestFloor = max a.highestFloor b.highestFloor
      }

-- | The group the cell belongs to in this combination.
keyOf :: Int -> Cell -> Text
keyOf mask cell =
  T.intercalate "|" [kept 3 cell.country, kept 2 cell.venue, kept 1 cell.size, kept 0 cell.block]
  where
    kept bit part = if testBit mask bit then part else "*"

-- | One map of groups per combination.
rollUp :: [Sale] -> [HashMap Text Group]
rollUp sales = [foldl' (addSale mask) HashMap.empty sales | mask <- [0 .. 15]]
  where
    addSale mask groups Sale {cell, sold, revenueCents} = HashMap.insertWith (<>) (keyOf mask cell) group groups
      where
        group =
          Group {cells = 1, impressions = cell.impressions, sold, revenueCents, highestFloor = cell.floorCents}

data Line = Line {key :: Text, group :: Group, fill :: Double, perThousand :: Double, runningShare :: Double}

report :: HashMap Text Group -> [Line]
report groups = zipWith toLine sorted (drop 1 (scanl (+) 0 revenues))
  where
    sorted = sortBy (comparing (\(key, group) -> (Down group.revenueCents, key))) (HashMap.toList groups)
    revenues = map (\(_, group) -> group.revenueCents) sorted
    total = sum revenues
    toLine (key, group) running =
      Line
        { key,
          group,
          fill = ratio group.sold group.impressions,
          perThousand = ratio (group.revenueCents * 1000) group.sold,
          runningShare = ratio running total
        }

-- | 0 if there is no whole.
ratio :: Int -> Int -> Double
ratio _ 0 = 0
ratio part whole = fromIntegral part / fromIntegral whole

hashLine :: Hash -> Line -> Hash
hashLine hash Line {key, group, fill, perThousand, runningShare} =
  foldl' addFloat (foldl' addInt (hash `addString` key) sums) [fill, perThousand, runningShare]
  where
    sums = [group.cells, group.impressions, group.sold, group.revenueCents, group.highestFloor]

iteration :: Vector Cell -> Word32 -> Word32
iteration cells seed = hashValue (foldl' hashLine (newHash `addInt` length table) table)
  where
    table = concatMap report (rollUp (evalState (sell cells) (newRng seed)))

main :: IO ()
main = do
  cells <- prepared (V.fromList (concatMap toCells (V.toList (makePool 8000 9))))
  run $ \i -> do
    everything <- opaque cells
    pure (iteration everything (fromIntegral i))
