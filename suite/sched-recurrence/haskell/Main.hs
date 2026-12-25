module Main (main) where

import Control.Monad (foldM, replicateM, when)
import Control.Monad.ST (ST, runST)
import Control.Monad.State.Strict (State, StateT, evalStateT, runState, state)
import Control.Monad.Trans.Class (lift)
import Data.Bits (shiftL, shiftR, testBit, (.&.))
import Data.IntSet (IntSet)
import Data.IntSet qualified as IntSet
import Data.List (sort)
import Data.Maybe (mapMaybe)
import Data.Vector.Mutable qualified as Boxed
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable (STVector)
import Data.Vector.Unboxed.Mutable qualified as M
import Data.Word (Word32)
import Lib

-- Dates

minutesPerDay, sunday, march, october :: Int
minutesPerDay = 1440
sunday = 6
march = 3
october = 10

-- | Months are counted from January of year 0, so that intervals can be added to them.
monthIndex :: Int -> Int -> Int
monthIndex year month = year * 12 + month - 1

-- | The day number of the first of the month. Years start in March here, which puts the leap day last.
firstOfMonth :: Int -> Int
firstOfMonth index = 365 * year + year `quot` 4 - year `quot` 100 + year `quot` 400 + daysBeforeMonth - 719_468
  where
    (year, monthsSinceMarch) = (index - 2) `quotRem` 12
    daysBeforeMonth = (153 * monthsSinceMarch + 2) `quot` 5

-- | The month that a day is in; the inverse of 'firstOfMonth'.
monthOf :: Int -> Int
monthOf day = (era * 400 + yearOfEra) * 12 + monthsSinceMarch + 2
  where
    (era, dayOfEra) = (day + 719_468) `quotRem` 146_097
    yearOfEra = (dayOfEra - dayOfEra `quot` 1460 + dayOfEra `quot` 36_524 - dayOfEra `quot` 146_096) `quot` 365
    dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra `quot` 4 - yearOfEra `quot` 100)
    monthsSinceMarch = (5 * dayOfYear + 2) `quot` 153

-- | 0 is Monday.
weekdayOf :: Int -> Int
weekdayOf day = (day + 3) `rem` 7

lastWeekdayOfMonth :: Int -> Int -> Int
lastWeekdayOfMonth month weekday = end - (weekdayOf end - weekday + 7) `rem` 7
  where
    end = firstOfMonth (month + 1) - 1

data Zone = Zone {offset :: Int, hasSummerTime :: Bool}

drawZone :: State Rng Zone
drawZone = do
  offset <- (\n -> 30 * (n - 22)) <$> below 49
  hasSummerTime <- (/= 0) <$> below 3
  pure Zone {offset, hasSummerTime}

isSummerTime :: Int -> Bool
isSummerTime minute = changeIn march <= minute && minute < changeIn october
  where
    year = monthOf (minute `quot` minutesPerDay) `quot` 12
    changeIn month = lastWeekdayOfMonth (monthIndex year month) sunday * minutesPerDay + 60

toUtc :: Zone -> Int -> Int
toUtc zone localMinute
  | zone.hasSummerTime && isSummerTime (standard - 60) = standard - 60
  | otherwise = standard
  where
    standard = localMinute - zone.offset

-- Rules

data Nth = First Int | Last

data Monthly = OnDay Int | OnWeekday Int Nth

data Pattern
  = Daily Int
  | -- | The weekdays are bits, Monday first.
    Weekly Int Int
  | Monthly Int Monthly

data End = Until Int | Count Int

data Rule = Rule
  { pattern' :: Pattern,
    firstDay :: Int,
    end :: End,
    excluded :: IntSet,
    -- | Local minutes from midnight; @to@ is above 1440 if the daypart ends the next day.
    from :: Int,
    to :: Int
  }

drawPattern :: State Rng Pattern
drawPattern =
  below 4 >>= \case
    0 -> Daily . (1 +) <$> below 3
    1 -> Weekly . (1 +) <$> below 3 <*> ((1 +) <$> below 127)
    2 -> Monthly . (1 +) <$> below 2 <*> (OnDay . (1 +) <$> below 31)
    _ -> Monthly . (1 +) <$> below 2 <*> (OnWeekday <$> below 7 <*> (nth <$> below 5))
  where
    nth n = if n == 0 then Last else First n

drawRule :: Int -> State Rng Rule
drawRule newYear = do
  pattern' <- drawPattern
  firstDay <- (newYear +) <$> below 120
  hasLastDay <- (== 0) <$> below 2
  end <- if hasLastDay then Until . (firstDay +) <$> below 365 else Count . (1 +) <$> below 200
  exclusions <- below 12
  excluded <- IntSet.fromList <$> replicateM exclusions ((firstDay +) <$> below 200)
  from <- (15 *) <$> below 96
  to <- (\n -> from + 15 * (1 + n)) <$> below 40
  pure Rule {pattern', firstDay, end, excluded, from, to}

dayIn :: Monthly -> Int -> Maybe Int
dayIn monthly month = case monthly of
  OnDay day
    | first + day - 1 < firstOfMonth (month + 1) -> Just (first + day - 1)
    | otherwise -> Nothing
  OnWeekday weekday Last -> Just (lastWeekdayOfMonth month weekday)
  OnWeekday weekday (First n) -> Just (first + (weekday - weekdayOf first + 7) `rem` 7 + 7 * (n - 1))
  where
    first = firstOfMonth month

-- | The days from the first to the last on which the pattern falls, in order.
matchingDays :: Pattern -> Int -> Int -> [Int]
matchingDays pattern' first final = case pattern' of
  Daily interval -> [first, first + interval .. final]
  Weekly interval weekdays ->
    filter isInside $
      [ monday + weekday
        | monday <- [first - weekdayOf first, first - weekdayOf first + 7 * interval .. final],
          weekday <- [0 .. 6],
          testBit weekdays weekday
      ]
  Monthly interval day ->
    filter isInside . mapMaybe (dayIn day) $
      takeWhile (\month -> firstOfMonth month <= final) (iterate (+ interval) (monthOf first))
  where
    isInside day = first <= day && day <= final

occurrences :: Rule -> Int -> [Int]
occurrences rule yearEnd = filter (`IntSet.notMember` rule.excluded) $ case rule.end of
  Until day -> matchingDays rule.pattern' rule.firstDay (min day yearEnd)
  Count count -> take count (matchingDays rule.pattern' rule.firstDay yearEnd)

-- The timer wheel

levelBits, levelSize, levelCount :: Int
levelBits = 6
levelSize = 1 `shiftL` levelBits
levelCount = 4

-- | Holds timers by number, from 0. Minutes are counted from the wheel's start.
data TimerWheel s = TimerWheel
  { due :: STVector s Int,
    bucket :: STVector s Int,
    previous :: STVector s Int,
    next :: STVector s Int,
    -- | First timer of each bucket, level by level.
    heads :: STVector s Int
  }

-- | Stands for no timer and for no bucket.
none :: Int
none = -1

newWheel :: Int -> ST s (TimerWheel s)
newWheel count = TimerWheel <$> perTimer <*> perTimer <*> perTimer <*> perTimer <*> perBucket
  where
    perTimer = M.replicate count none
    perBucket = M.replicate (levelCount * levelSize) none

-- | The timer must not be scheduled yet. One that is overdue fires in the next minute.
schedule :: TimerWheel s -> Int -> Int -> Int -> ST s ()
schedule wheel now timer due = do
  M.write wheel.due timer (max due (now + 1))
  link wheel now timer

link :: TimerWheel s -> Int -> Int -> ST s ()
link wheel now timer = do
  due <- M.read wheel.due timer
  let wait = due - now
      level = until (\l -> wait < 1 `shiftL` ((l + 1) * levelBits)) (+ 1) 0
      bucket = bucketAt level due
  next <- M.exchange wheel.heads bucket timer
  M.write wheel.bucket timer bucket
  M.write wheel.previous timer none
  M.write wheel.next timer next
  when (next /= none) $ M.write wheel.previous next timer

-- | The bucket of a level that a minute falls in.
bucketAt :: Int -> Int -> Int
bucketAt level minute = level * levelSize + (minute `shiftR` (level * levelBits)) .&. (levelSize - 1)

-- | The timer must be scheduled.
unschedule :: TimerWheel s -> Int -> ST s ()
unschedule wheel timer = do
  bucket <- M.exchange wheel.bucket timer none
  previous <- M.read wheel.previous timer
  next <- M.read wheel.next timer
  if previous == none then M.write wheel.heads bucket next else M.write wheel.next previous next
  when (next /= none) $ M.write wheel.previous next previous

timersIn :: TimerWheel s -> Int -> ST s [Int]
timersIn wheel bucket = M.read wheel.heads bucket >>= go
  where
    go timer
      | timer == none = pure []
      | otherwise = (timer :) <$> (M.read wheel.next timer >>= go)

-- | Returns the timers that are due now, in order. Call 'takeDue' before firing each.
tick :: TimerWheel s -> Int -> ST s [Int]
tick wheel now = do
  mapM_ cascade (takeWhile (\level -> now .&. ((1 `shiftL` (level * levelBits)) - 1) == 0) [1 .. levelCount - 1])
  sort <$> timersIn wheel (bucketAt 0 now)
  where
    -- Spreads the current bucket of a level over the levels below.
    cascade level = do
      timers <- timersIn wheel (bucketAt level now)
      M.write wheel.heads (bucketAt level now) none
      mapM_ (link wheel now) timers

-- | Unschedules a due timer; false if firing an earlier one has already cancelled or postponed it.
takeDue :: TimerWheel s -> Int -> Int -> ST s Bool
takeDue wheel now timer = do
  bucket <- M.read wheel.bucket timer
  let isDue = bucket == bucketAt 0 now
  when isDue $ unschedule wheel timer
  pure isDue

-- The playout

ruleCount, zonesPerRule, daysBefore, wheelDays :: Int
ruleCount = 300
zonesPerRule = 8
daysBefore = 2
wheelDays = 370

-- | Rule, start and end of every occurrence of random rules, in minutes from 'daysBefore' days before the year.
drawPlays :: Int -> State Rng (U.Vector (Int, Int, Int))
drawPlays year = U.fromList . concat <$> mapM playsOf [0 .. ruleCount - 1]
  where
    newYear = firstOfMonth (monthIndex year 1)
    yearEnd = firstOfMonth (monthIndex (year + 1) 1) - 1
    epoch = (newYear - daysBefore) * minutesPerDay
    playsOf number = do
      rule <- drawRule newYear
      zones <- replicateM zonesPerRule drawZone
      let days = occurrences rule yearEnd
          at zone day minute = toUtc zone (day * minutesPerDay + minute) - epoch
      pure [(number, at zone day rule.from, at zone day rule.to) | zone <- zones, day <- days]

data Status = Waiting | Live | Ended | Cancelled
  deriving stock (Eq)

-- | Starts and ends plays as the wheel's timers fire; a play's timer has the play's number.
data Playout s = Playout
  { rules :: U.Vector Int,
    statuses :: Boxed.STVector s Status,
    starts :: STVector s Int,
    ends :: STVector s Int,
    -- | By rule.
    live :: STVector s Int,
    wheel :: TimerWheel s
  }

newPlayout :: U.Vector (Int, Int, Int) -> ST s (Playout s)
newPlayout plays = do
  let (rules, startTimes, endTimes) = U.unzip3 plays
  statuses <- Boxed.replicate (U.length plays) Waiting
  starts <- U.thaw startTimes
  ends <- U.thaw endTimes
  live <- M.replicate ruleCount 0
  wheel <- newWheel (U.length plays)
  U.imapM_ (schedule wheel 0) startTimes
  pure Playout {rules, statuses, starts, ends, live, wheel}

-- | Starts or ends the play; true if it started.
fire :: Playout s -> Int -> Int -> ST s Bool
fire playout now play = do
  status <- Boxed.read playout.statuses play
  if status == Live
    then do
      Boxed.write playout.statuses play Ended
      M.modify playout.live (subtract 1) rule
      pure False
    else do
      Boxed.write playout.statuses play Live
      M.modify playout.live (+ 1) rule
      M.read playout.ends play >>= schedule playout.wheel now play
      pure True
  where
    rule = playout.rules U.! play

-- | False if the play had ended or was cancelled before.
cancel :: Playout s -> Int -> ST s Bool
cancel playout play = do
  status <- Boxed.read playout.statuses play
  if status == Ended || status == Cancelled
    then pure False
    else do
      when (status == Live) $ M.modify playout.live (subtract 1) (playout.rules U.! play)
      Boxed.write playout.statuses play Cancelled
      unschedule playout.wheel play
      pure True

-- | False if the play has started or was cancelled.
postpone :: Playout s -> Int -> Int -> Int -> ST s Bool
postpone playout now play minutes = do
  status <- Boxed.read playout.statuses play
  if status /= Waiting
    then pure False
    else do
      M.modify playout.starts (+ minutes) play
      M.modify playout.ends (+ minutes) play
      unschedule playout.wheel play
      M.read playout.starts play >>= schedule playout.wheel now play
      pure True

data Tally = Tally {hash :: Hash, cancelled :: Int, postponed :: Int}

-- | Fires the timer, which may cancel or postpone another play.
handle :: Playout s -> Int -> Tally -> Int -> StateT Rng (ST s) Tally
handle playout now tally play = do
  started <- lift (fire playout now play)
  live <- lift (M.read playout.live (playout.rules U.! play))
  let hash = tally.hash `addInt` now `addInt` play `addInt` live
  change <- if started then below 16 else pure none
  case change of
    0 -> do
      other <- below count
      took <- lift (cancel playout other)
      pure $! Tally {hash, cancelled = tally.cancelled + fromEnum took, postponed = tally.postponed}
    1 -> do
      other <- below count
      minutes <- (1 +) <$> below 4320
      took <- lift (postpone playout now other minutes)
      pure $! Tally {hash, cancelled = tally.cancelled, postponed = tally.postponed + fromEnum took}
    _ -> pure $! Tally {hash, cancelled = tally.cancelled, postponed = tally.postponed}
  where
    count = U.length playout.rules

minutePasses :: Playout s -> Tally -> Int -> StateT Rng (ST s) Tally
minutePasses playout before now = lift (tick playout.wheel now) >>= foldM fireDue before
  where
    fireDue tally play = do
      isDue <- lift (takeDue playout.wheel now play)
      if isDue then handle playout now tally play else pure tally

iteration :: StateT Rng (ST s) Word32
iteration = do
  year <- (2026 +) <$> below 4
  plays <- state (runState (drawPlays year))
  playout <- lift (newPlayout plays)
  let start = Tally {hash = newHash, cancelled = 0, postponed = 0}
  end <- foldM (minutePasses playout) start [1 .. wheelDays * minutesPerDay]
  pure (hashValue (foldl' addInt end.hash [U.length plays, end.cancelled, end.postponed]))

main :: IO ()
main = run $ \i -> pure (runST (evalStateT iteration (newRng (fromIntegral i))))
