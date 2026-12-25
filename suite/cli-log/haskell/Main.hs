module Main (main) where

import Control.Monad (guard)
import Data.Foldable (find)
import Data.HashMap.Strict (HashMap)
import Data.HashMap.Strict qualified as HashMap
import Data.HashSet (HashSet)
import Data.HashSet qualified as HashSet
import Data.List (sortBy, sortOn)
import Data.Maybe (fromMaybe, mapMaybe)
import Data.Ord (Down (..))
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.IO.Utf8 qualified as T
import Data.Text.Read qualified as T
import Data.Vector.Algorithms.Intro qualified as Intro
import Data.Vector.Unboxed (Vector)
import Data.Vector.Unboxed qualified as U
import System.Environment (getArgs)
import System.Exit (die)

data Status = Ok | Failed | Skipped
  deriving stock (Bounded, Enum, Eq)

statusName :: Status -> Text
statusName Ok = "ok"
statusName Failed = "failed"
statusName Skipped = "skipped"

data Play = Play
  { hour :: Int,
    screen :: Text,
    campaign :: Text,
    shownMs :: Int,
    loadMs :: Int,
    status :: Status
  }

-- | 'Nothing' if the line is unreadable.
parsePlay :: Text -> Maybe Play
parsePlay line = do
  [time, screen, campaign, shown, load, name] <- Just (T.split (== ' ') line)
  guard (T.length time == 24)
  hour <- wholeNumber (T.take 2 (T.drop 11 time))
  guard (hour < 24)
  shownMs <- wholeNumber shown
  loadMs <- wholeNumber load
  status <- find ((== name) . statusName) [minBound ..]
  pure Play {hour, screen, campaign, shownMs, loadMs, status}

wholeNumber :: Text -> Maybe Int
wholeNumber text = case T.decimal text of
  Right (n, "") -> Just n
  _ -> Nothing

data ScreenStats = ScreenStats {plays :: Int, failed :: Int, shownMs :: Int}

data CampaignStats = CampaignStats {plays :: Int, shownMs :: Int, screens :: HashSet Text}

groupBy :: (Play -> Text) -> (Maybe stats -> Play -> stats) -> [Play] -> HashMap Text stats
groupBy key add = foldl' addPlay HashMap.empty
  where
    addPlay groups play = HashMap.alter (\stats -> Just (add stats play)) (key play) groups

addToScreen :: Maybe ScreenStats -> Play -> ScreenStats
addToScreen before play =
  ScreenStats
    { plays = stats.plays + 1,
      failed = stats.failed + fromEnum (play.status == Failed),
      shownMs = stats.shownMs + play.shownMs
    }
  where
    stats = fromMaybe ScreenStats {plays = 0, failed = 0, shownMs = 0} before

addToCampaign :: Maybe CampaignStats -> Play -> CampaignStats
addToCampaign before play =
  CampaignStats
    { plays = stats.plays + 1,
      shownMs = stats.shownMs + play.shownMs,
      screens = HashSet.insert play.screen stats.screens
    }
  where
    stats = fromMaybe CampaignStats {plays = 0, shownMs = 0, screens = HashSet.empty} before

countBy :: Int -> (Play -> Int) -> [Play] -> Vector Int
countBy size key plays = U.accum (+) (U.replicate size 0) [(key play, 1) | play <- plays]

report :: [Text] -> Text
report logged =
  T.unlines . concat $
    [ [T.concat [count (length logged), " lines, ", count (length plays), " plays, ", count unreadable, " unreadable"]],
      [T.intercalate ", " [statusName status <> " " <> count (statuses U.! fromEnum status) | status <- [minBound ..]]],
      ["load time in ms: " <> T.intercalate ", " (map percentile [50, 90, 95, 99, 100])],
      ["", "Plays per hour"],
      zipWith hourLine [0 ..] (U.toList perHour),
      ["", "Top screens of " <> T.show (length byScreen)],
      map screenLine (take 10 (sortOn (\(screen, stats) -> (Down stats.shownMs, screen)) byScreen)),
      ["", "Top campaigns of " <> T.show (length byCampaign)],
      map campaignLine (take 10 (sortOn (\(campaign, stats) -> (Down stats.shownMs, campaign)) byCampaign)),
      ["", "Least reliable screens"],
      map failureLine (take 10 (sortBy worstFirst (filter (\(_, stats) -> stats.plays >= 100) byScreen)))
    ]
  where
    plays = mapMaybe parsePlay logged
    unreadable = length logged - length plays
    statuses = countBy 3 (\play -> fromEnum play.status) plays
    perHour = countBy 24 (.hour) plays
    loadsMs = U.modify Intro.sort (U.fromList (map (.loadMs) plays))
    byScreen = HashMap.toList (groupBy (.screen) addToScreen plays)
    byCampaign = HashMap.toList (groupBy (.campaign) addToCampaign plays)
    totalMs = sum [stats.shownMs | (_, stats) <- byScreen]

    percentile p = T.concat ["p", T.show p, " ", T.show (fromMaybe 0 (loadsMs U.!? (rank - 1)))]
      where
        rank = (p * U.length loadsMs + 99) `quot` 100

    hourLine :: Int -> Int -> Text
    hourLine hour n = T.concat ["  ", padded 2 hour, " ", T.justifyRight 7 ' ' (count n), " ", T.replicate bar "#"]
      where
        bar = n * 40 `quot` max 1 (U.maximum perHour)

    screenLine (screen, stats) = topLine screen stats.plays stats.shownMs
    campaignLine (campaign, stats) =
      T.concat [topLine campaign stats.plays stats.shownMs, " on ", T.show (HashSet.size stats.screens), " screens"]
    topLine name n shownMs =
      T.concat
        [ "  ",
          T.justifyLeft 12 ' ' name,
          " ",
          T.justifyRight 7 ' ' (count n),
          " plays ",
          T.justifyRight 10 ' ' (duration shownMs),
          " ",
          T.justifyRight 6 ' ' (percent shownMs totalMs)
        ]

    failureLine (screen, stats) =
      T.concat
        [ "  ",
          T.justifyLeft 12 ' ' screen,
          " ",
          T.justifyRight 7 ' ' (count stats.failed),
          " of ",
          count stats.plays,
          " failed, ",
          percent stats.failed stats.plays
        ]

-- | By share of failures, then by name.
worstFirst :: (Text, ScreenStats) -> (Text, ScreenStats) -> Ordering
worstFirst (nameA, a) (nameB, b) = compare (b.failed * a.plays) (a.failed * b.plays) <> compare nameA nameB

-- | With zeros in front.
padded :: Int -> Int -> Text
padded width n = T.justifyRight width '0' (T.show n)

-- | With a comma before every three digits.
count :: Int -> Text
count n
  | n < 1000 = T.show n
  | otherwise = T.concat [count (n `quot` 1000), ",", padded 3 (n `rem` 1000)]

duration :: Int -> Text
duration ms = T.concat [T.show (minutes `quot` 60), ":", padded 2 (minutes `rem` 60), ":", padded 2 (seconds `rem` 60)]
  where
    minutes = seconds `quot` 60
    seconds = ms `quot` 1000

-- | One decimal, rounded half up.
percent :: Int -> Int -> Text
percent part whole = T.concat [T.show (tenths `quot` 10), ".", T.show (tenths `rem` 10), "%"]
  where
    tenths = (part * 2000 + whole) `quot` (whole * 2)

main :: IO ()
main = do
  args <- getArgs
  case args of
    path : _ -> T.readFile path >>= T.putStr . report . T.lines
    [] -> die "usage: cli-log <file>"
