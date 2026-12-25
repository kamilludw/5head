module Main (main) where

import Control.Applicative ((<|>))
import Control.Monad (foldM, replicateM)
import Control.Monad.State.Strict (State, evalState)
import Data.List (find)
import Data.Maybe (fromMaybe)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Read qualified as Read
import Data.Vector (Vector, (!), (!?))
import Data.Vector qualified as V
import Data.Vector.Unboxed qualified as U
import Data.Word (Word32)
import Lib

expressionCount, instantCount, fireCount, lastInstant, searchYears, minutesPerDay :: Int
expressionCount = 6_000
instantCount = 6
fireCount = 5
lastInstant = 60_000_000
searchYears = 10
minutesPerDay = 1440

damages :: Vector Text
damages = V.fromList ["?", "x", "-", "/", ",", "*", "9", " "]

-- Dates

data Date = Date {year :: Int, month :: Int, day :: Int}

-- | The day number of a date. Years start in March here, which puts the leap day last.
daysFromCivil :: Date -> Int
daysFromCivil Date {year = civilYear, month, day} =
  365 * year + leapDays + (153 * monthsSinceMarch + 2) `quot` 5 + day - 1 - 719_468
  where
    year = if month > 2 then civilYear else civilYear - 1
    monthsSinceMarch = (month + 9) `rem` 12
    leapDays = year `quot` 4 - year `quot` 100 + year `quot` 400

-- | The inverse of 'daysFromCivil', for days from 1970 on.
civilFromDays :: Int -> Date
civilFromDays dayNumber =
  Date
    { year = era * 400 + yearOfEra + (if month <= 2 then 1 else 0),
      month,
      day = dayOfYear - (153 * monthsSinceMarch + 2) `quot` 5 + 1
    }
  where
    (era, dayOfEra) = (dayNumber + 719_468) `quotRem` 146_097
    yearOfEra = (dayOfEra - dayOfEra `quot` 1460 + dayOfEra `quot` 36_524 - dayOfEra `quot` 146_096) `quot` 365
    dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra `quot` 4 - yearOfEra `quot` 100)
    monthsSinceMarch = (5 * dayOfYear + 2) `quot` 153
    month = if monthsSinceMarch < 10 then monthsSinceMarch + 3 else monthsSinceMarch - 9

daysInMonth :: Int -> Int -> Int
daysInMonth year month
  | month == 2 = if isLeap then 29 else 28
  | month `elem` [4, 6, 9, 11] = 30
  | otherwise = 31
  where
    isLeap = year `rem` 4 == 0 && (year `rem` 100 /= 0 || year `rem` 400 == 0)

-- Parsing

data Field = Field {index :: Int, low :: Int, high :: Int, names :: Vector Text}

minuteField, hourField, dayField, monthField, weekdayField :: Field
minuteField = Field {index = 0, low = 0, high = 59, names = V.empty}
hourField = Field {index = 1, low = 0, high = 23, names = V.empty}
dayField = Field {index = 2, low = 1, high = 31, names = V.empty}
monthField =
  Field
    { index = 3,
      low = 1,
      high = 12,
      names = V.fromList ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]
    }
weekdayField =
  Field {index = 4, low = 0, high = 7, names = V.fromList ["SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT"]}

data ErrorKind = FieldCount | BadValue | OutOfRange | ReversedRange | BadStep
  deriving stock (Enum)

-- | What is wrong, and in which field.
data CronError = CronError ErrorKind Int

-- | The values of each field, ascending.
data Schedule = Schedule
  { minutes :: U.Vector Int,
    hours :: U.Vector Int,
    days :: U.Vector Int,
    months :: U.Vector Int,
    -- | 0 is Sunday.
    weekdays :: U.Vector Int,
    -- | Whether a matching day of the month or a matching weekday is enough.
    eitherDay :: Bool
  }

readNumber :: Text -> Maybe Int
readNumber text = case Read.decimal text of
  Right (number, rest) | T.null rest -> Just number
  _ -> Nothing

parseValue :: Field -> Text -> Either CronError Int
parseValue field text = case readNumber text <|> named of
  Nothing -> Left (CronError BadValue field.index)
  Just value
    | value < field.low || value > field.high -> Left (CronError OutOfRange field.index)
    | otherwise -> Right value
  where
    named = (field.low +) <$> V.elemIndex (T.toUpper text) field.names

-- | The values that an item stands for.
parseItem :: Field -> Text -> Either CronError [Int]
parseItem field text = do
  (from, to) <- parseRange
  if from > to then Left (CronError ReversedRange field.index) else pure ()
  step <- case T.uncons slashAndStep of
    Nothing -> Right 1
    Just (_, digits) -> case readNumber digits of
      Just step | step > 0 -> Right step
      _ -> Left (CronError BadStep field.index)
  pure [from, from + step .. to]
  where
    (range, slashAndStep) = T.breakOn "/" text
    (first, dashAndLast) = T.breakOn "-" range
    parseRange
      | range == "*" = Right (field.low, field.high)
      | not (T.null dashAndLast) = (,) <$> parseValue field first <*> parseValue field (T.drop 1 dashAndLast)
      | T.null slashAndStep = (\value -> (value, value)) <$> parseValue field range
      | otherwise = (,field.high) <$> parseValue field range

parseField :: Field -> Text -> Either CronError (U.Vector Int)
parseField field text = do
  items <- mapM (parseItem field) (T.splitOn "," text)
  let allowed = U.replicate (field.high + 1) False U.// [(value, True) | values <- items, value <- values]
  pure $! U.elemIndices True allowed

-- | Sunday is both 0 and 7 in an expression, and 0 from here on.
foldSunday :: U.Vector Int -> U.Vector Int
foldSunday weekdays
  | U.last weekdays /= 7 = weekdays
  | U.head weekdays == 0 = U.init weekdays
  | otherwise = U.cons 0 (U.init weekdays)

parseSchedule :: Text -> Either CronError Schedule
parseSchedule expression = case T.splitOn " " expression of
  [minuteText, hourText, dayText, monthText, weekdayText] -> do
    minutes <- parseField minuteField minuteText
    hours <- parseField hourField hourText
    days <- parseField dayField dayText
    months <- parseField monthField monthText
    weekdays <- foldSunday <$> parseField weekdayField weekdayText
    let eitherDay = not ("*" `T.isPrefixOf` dayText || "*" `T.isPrefixOf` weekdayText)
    pure Schedule {minutes, hours, days, months, weekdays, eitherDay}
  _ -> Left (CronError FieldCount 0)

-- Firing

-- | The first matching minute of the day that is not before the given one.
nextTime :: Schedule -> Int -> Maybe Int
nextTime schedule from = thisHour <|> laterHour
  where
    (hour, minute) = from `quotRem` 60
    thisHour
      | U.elem hour schedule.hours = (hour * 60 +) <$> U.find (>= minute) schedule.minutes
      | otherwise = Nothing
    laterHour = (\later -> later * 60 + U.head schedule.minutes) <$> U.find (> hour) schedule.hours

-- | The first matching day that is not before the given one.
nextDay :: Schedule -> Int -> Maybe Int
nextDay schedule from = go start.year start.month start.day
  where
    start = civilFromDays from
    go year month day
      | year > start.year + searchYears = Nothing
      | month > 12 = go (year + 1) 1 1
      | U.elem month schedule.months,
        Just found <- find matches [beforeMonth + day .. beforeMonth + daysInMonth year month] =
          Just found
      | otherwise = go year (month + 1) 1
      where
        beforeMonth = daysFromCivil Date {year, month, day = 1} - 1
        matches dayNumber = inDays && inWeekdays || schedule.eitherDay && (inDays || inWeekdays)
          where
            inDays = U.elem (dayNumber - beforeMonth) schedule.days
            -- 1970-01-01 was a Thursday.
            inWeekdays = U.elem ((dayNumber + 4) `rem` 7) schedule.weekdays

nextFire :: Schedule -> Int -> Maybe Int
nextFire schedule after = fireOn <$> nextDay schedule (maybe (today + 1) (const today) time)
  where
    (today, minuteOfDay) = (after + 1) `quotRem` minutesPerDay
    time = nextTime schedule minuteOfDay
    firstTime = U.head schedule.hours * 60 + U.head schedule.minutes
    fireOn day = day * minutesPerDay + (if day == today then fromMaybe firstTime time else firstTime)

-- Drawing

drawValue :: Field -> State Rng Int
drawValue field = (field.low +) <$> below (field.high - field.low + 1)

drawField :: Field -> State Rng Text
drawField field = do
  kind <- below 8
  named <- (== 0) <$> below 2
  let write value = case field.names !? (value - field.low) of
        Just name | named -> name
        _ -> T.show value
      drawItem = do
        shape <- below 4
        a <- drawValue field
        if shape < 2
          then pure (write a)
          else do
            b <- drawValue field
            let range = T.concat [write (min a b), "-", write (max a b)]
            if shape == 2 then pure range else withStep range <$> below 6
      withStep range n = T.concat [range, "/", T.show (2 + n)]
  case kind of
    3 -> withStep "*" <$> below 14
    4 -> withStep . write <$> drawValue field <*> below 6
    _
      | kind < 3 -> pure "*"
      | otherwise -> do
          items <- (1 +) <$> below 3
          T.intercalate "," <$> replicateM items drawItem

drawExpression :: State Rng Text
drawExpression = do
  written <- T.unwords <$> mapM drawField [minuteField, hourField, dayField, monthField, weekdayField]
  lower <- (== 0) <$> below 4
  let text = if lower then T.toLower written else written
  damaged <- (== 0) <$> below 12
  if not damaged
    then pure text
    else do
      (before, after) <- (`T.splitAt` text) <$> below (T.length text)
      damage <- (damages !) <$> below (V.length damages)
      pure (T.concat [before, damage, T.drop 1 after])

hashFires :: Schedule -> Hash -> Int -> Hash
hashFires schedule = go fireCount
  where
    go :: Int -> Hash -> Int -> Hash
    go 0 hash _ = hash
    go n hash minute = case nextFire schedule minute of
      Nothing -> addInt hash 0
      Just next -> go (n - 1) (addInt hash next) next

hashExpression :: Hash -> State Rng Hash
hashExpression hash = do
  expression <- drawExpression
  case parseSchedule expression of
    Left (CronError kind field) -> pure (hash `addInt` fromEnum kind `addInt` field)
    Right schedule -> foldl' (hashFires schedule) hash <$> replicateM instantCount (below lastInstant)

main :: IO ()
main = run $ \i -> do
  let hashes = foldM (\hash _ -> hashExpression hash) newHash [1 .. expressionCount]
  pure (hashValue (evalState hashes (newRng (fromIntegral i))) :: Word32)
