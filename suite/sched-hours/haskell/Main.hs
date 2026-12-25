module Main (main) where

import Control.DeepSeq (NFData)
import Control.Monad (replicateM)
import Control.Monad.State.Strict (State, evalState)
import Data.Bits (testBit)
import Data.List (sort)
import Data.Vector (Vector, (!))
import Data.Vector qualified as V
import Data.Vector.Unboxed qualified as U
import Data.Word (Word32)
import GHC.Generics (Generic)
import Lib
import Prelude hiding (subtract)

screenCount, campaignCount, windowDays, daysBeforeChange, minutesPerDay, march, october :: Int
screenCount = 12_000
campaignCount = 60
windowDays = 21
-- From the start of the window to the Sunday of the change.
daysBeforeChange = 13
minutesPerDay = 1440
march = 3
october = 10

-- | Minutes; @to@ is exclusive. Whether they are local or UTC depends on where it is used.
data Interval = Interval {from :: Int, to :: Int}
  deriving stock (Eq, Generic, Ord)

instance NFData Interval

data Zone = Zone {offset :: Int, hasSummerTime :: Bool}

zones :: Vector Zone
zones = V.fromList [Zone (-60) True, Zone 0 True, Zone 60 True, Zone 120 True, Zone 0 False, Zone 180 False]

-- Dates

-- | The day number of a date. Years start in March here, which puts the leap day last.
daysFromCivil :: Int -> Int -> Int -> Int
daysFromCivil civilYear month day =
  365 * year + leapDays + (153 * monthsSinceMarch + 2) `quot` 5 + day - 1 - 719_468
  where
    year = if month > 2 then civilYear else civilYear - 1
    monthsSinceMarch = (month + 9) `rem` 12
    leapDays = year `quot` 4 - year `quot` 100 + year `quot` 400

-- | The last Sunday of a month with 31 days.
lastSunday :: Int -> Int -> Int
lastSunday year month = end - (end + 4) `rem` 7 -- 1970-01-01 was a Thursday.
  where
    end = daysFromCivil year month 31

-- | When summer time is in force in a year, in UTC.
summerTime :: Int -> Interval
summerTime year = Interval {from = changeIn march, to = changeIn october}
  where
    changeIn month = lastSunday year month * minutesPerDay + 60

-- Intervals

contains :: Interval -> Int -> Bool
contains interval minute = interval.from <= minute && minute < interval.to

-- | Moves minutes of the day to a day.
onDay :: Int -> Interval -> Interval
onDay day Interval {from, to} = Interval {from = day * minutesPerDay + from, to = day * minutesPerDay + to}

toUtc :: Interval -> Zone -> Int -> Int
toUtc summer zone local
  | not zone.hasSummerTime = standard
  | summer `contains` ahead = ahead
  -- Neither reading is right for a minute that the clocks skip.
  | summer `contains` standard = summer.from
  | otherwise = standard
  where
    standard = local - zone.offset
    ahead = standard - 60

toUtcIntervals :: Interval -> Zone -> [Interval] -> [Interval]
toUtcIntervals summer zone locals = normalise (filter (\interval -> interval.from < interval.to) (map move locals))
  where
    move Interval {from, to} = Interval {from = toUtc summer zone from, to = toUtc summer zone to}

-- | Sorts the intervals and joins those that overlap or touch.
normalise :: [Interval] -> [Interval]
normalise = joinUp . sort
  where
    joinUp (a : b : others)
      | b.from <= a.to = joinUp (Interval {from = a.from, to = max a.to b.to} : others)
      | otherwise = a : joinUp (b : others)
    joinUp short = short

subtract :: [Interval] -> [Interval] -> [Interval]
subtract (x : xs) (hole : holes)
  | hole.to <= x.from = subtract (x : xs) holes
  | hole.from >= x.to = x : subtract xs (hole : holes)
  | hole.from > x.from = Interval {from = x.from, to = hole.from} : afterHole
  | otherwise = afterHole
  where
    afterHole
      | hole.to < x.to = subtract (Interval {from = hole.to, to = x.to} : xs) holes
      | otherwise = subtract xs (hole : holes)
subtract intervals _ = intervals

intersect :: [Interval] -> [Interval] -> [Interval]
intersect (x : xs) (y : ys)
  | from < to = Interval {from, to} : others
  | otherwise = others
  where
    from = max x.from y.from
    to = min x.to y.to
    others = if x.to < y.to then intersect xs (y : ys) else intersect (x : xs) ys
intersect _ _ = []

-- Screens and campaigns

-- | A number of quarters of an hour, in minutes.
quarters :: Int -> State Rng Int
quarters n = (15 *) <$> below n

data Screen = Screen
  { zone :: Int,
    -- | Opening hours per weekday, Monday first, in local minutes of the day; they may end after midnight.
    hours :: [[Interval]]
  }
  deriving stock (Generic)

instance NFData Screen

drawScreen :: State Rng Screen
drawScreen = do
  zone <- below (V.length zones)
  style <- below 5
  hours <- if style == 0 then pure (replicate 7 [Interval 0 minutesPerDay]) else replicateM 7 (drawHours (style == 4))
  pure Screen {zone, hours}

drawHours :: Bool -> State Rng [Interval]
drawHours closesForLunch = do
  isClosed <- (== 0) <$> below 8
  if isClosed
    then pure []
    else do
      from <- (15 * 20 +) <$> quarters 24
      to <- (15 * 72 +) <$> quarters 36
      if not closesForLunch
        then pure [Interval {from, to}]
        else do
          lunch <- (15 * 48 +) <$> quarters 8
          back <- (lunch + 15 +) <$> quarters 6
          pure [Interval {from, to = lunch}, Interval {from = back, to}]

-- | When the screen is open, in UTC. The exceptions are in local time.
availability :: Int -> Interval -> Screen -> [Interval] -> [Interval]
availability windowStart summer screen exceptions = inUtc locals `subtract` inUtc exceptions
  where
    inUtc = toUtcIntervals summer (zones ! screen.zone)
    locals = concat (zipWith (map . onDay) [windowStart .. windowStart + windowDays - 1] (cycle screen.hours))

data Campaign = Campaign
  { -- | It runs on every @step@th screen, from @offset@ on.
    step :: Int,
    offset :: Int,
    -- | When it may run, in UTC, by zone.
    dayparts :: Vector [Interval]
  }

drawCampaign :: Int -> Interval -> State Rng Campaign
drawCampaign windowStart summer = do
  first <- below 14
  dayCount <- (1 +) <$> below (windowDays - first)
  weekdays <- (1 +) <$> below 127
  daypartCount <- (1 +) <$> below 2
  parts <- replicateM daypartCount $ do
    from <- quarters 96
    to <- (from + 15 * 4 +) <$> quarters 48
    pure Interval {from, to}
  step <- (3 +) <$> below 8
  offset <- below step
  let days = [windowStart + day | day <- [first .. first + dayCount - 1], testBit (weekdays :: Int) (day `rem` 7)]
      locals = [onDay day part | day <- days, part <- parts]
  pure Campaign {step, offset, dayparts = V.map (\zone -> toUtcIntervals summer zone locals) zones}

-- | Local times at which the screen is closed although its opening hours say otherwise.
drawExceptions :: Int -> State Rng [Interval]
drawExceptions windowStart = do
  count <- below 4
  replicateM count $ do
    day <- (windowStart +) <$> below windowDays
    isWholeDays <- (== 0) <$> below 3
    onDay day <$> if isWholeDays then wholeDays <$> below 3 else drawPart
  where
    wholeDays n = Interval {from = 0, to = minutesPerDay * (1 + n)}
    drawPart = do
      from <- quarters 96
      to <- (from + 15 +) <$> quarters 32
      pure Interval {from, to}

-- | The hash so far, and the minutes of each campaign.
data Tally = Tally {hash :: Hash, minutes :: U.Vector Int}

addScreen :: Vector Campaign -> Tally -> Int -> Int -> [Interval] -> Tally
addScreen campaigns tally number zone available =
  Tally {hash = foldl' hashShare opening shares, minutes = U.accum (+) tally.minutes [(c, n) | (c, _, n) <- shares]}
  where
    opening = foldl' (\hash interval -> hash `addInt` interval.from `addInt` interval.to) tally.hash available
    hashShare hash (_, slotCount, n) = hash `addInt` slotCount `addInt` n
    -- Each campaign on the screen, with the number of its intervals and their minutes.
    shares =
      [ (c, length slots, sum (map (\slot -> slot.to - slot.from) slots))
        | (c, campaign) <- V.toList (V.indexed campaigns),
          number `rem` campaign.step == campaign.offset,
          let slots = intersect available (campaign.dayparts ! zone)
      ]

iteration :: Vector Screen -> State Rng Word32
iteration screens = do
  year <- (2026 +) <$> below 20
  month <- (\n -> if n == 0 then march else october) <$> below 2
  let windowStart = lastSunday year month - daysBeforeChange
      summer = summerTime year
  campaigns <- V.replicateM campaignCount (drawCampaign windowStart summer)
  let visit tally number screen = do
        available <- availability windowStart summer screen <$> drawExceptions windowStart
        pure $! addScreen campaigns tally number screen.zone available
  end <- V.ifoldM' visit Tally {hash = newHash, minutes = U.replicate campaignCount 0} screens
  pure (hashValue (U.foldl' addInt end.hash end.minutes))

main :: IO ()
main = do
  input <- prepared (evalState (V.replicateM screenCount drawScreen) (newRng 1))
  run $ \i -> do
    screens <- opaque input
    pure (evalState (iteration screens) (newRng (fromIntegral i)))
