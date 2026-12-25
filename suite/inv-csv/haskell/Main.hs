module Main (main) where

import Control.DeepSeq (NFData)
import Control.Monad (guard, zipWithM)
import Control.Monad.State.Strict (State, evalState)
import Data.ByteString (ByteString)
import Data.ByteString qualified as B
import Data.ByteString.Char8 qualified as BC
import Data.Char (digitToInt, isDigit, isSpace, toLower, toUpper)
import Data.Foldable (toList)
import Data.HashMap.Strict (HashMap)
import Data.HashMap.Strict qualified as HashMap
import Data.HashSet (HashSet)
import Data.HashSet qualified as HashSet
import Data.Maybe (fromMaybe)
import Data.Ratio ((%))
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as T
import Data.Vector (Vector, (!))
import Data.Vector qualified as V
import Data.Vector.Unboxed qualified as U
import GHC.Generics (Generic)
import Lib
import Lib.Pool

-- --- Parsing

data Row = Row
  { -- | Where it starts, counted from 1.
    line :: Int,
    cells :: [ByteString],
    malformed :: Bool
  }

data CellState
  = Start
  | Bare
  | Quoted
  | -- | Behind the quote at this position.
    Closed Int
  deriving stock (Eq)

-- | Skips blank rows.
readRows :: ByteString -> [Row]
readRows text = filter (not . isBlank) (rowsFrom 0 1)
  where
    rowsFrom pos line
      | pos >= B.length text = []
      | otherwise = row : rowsFrom nextPos nextLine
      where
        (row, nextPos, nextLine) = readRow text pos line
    isBlank row = case row.cells of
      [cell] -> BC.all isSpace cell
      _ -> False

-- | The row that starts at the position and line, with the position and line of the next one.
readRow :: ByteString -> Int -> Int -> (Row, Int, Int)
readRow text start firstLine = go start firstLine Start start [] False []
  where
    -- The current cell begins at @from@; @pieces@ has what comes before a doubled quote. Both lists are in reverse.
    go :: Int -> Int -> CellState -> Int -> [ByteString] -> Bool -> [ByteString] -> (Row, Int, Int)
    go pos line state from pieces malformed cells
      | pos == B.length text = (endRow (malformed || state == Quoted), pos, line)
      | otherwise = case (state, char) of
          (Quoted, '"') -> continue (Closed pos)
          (Quoted, _) -> continue Quoted
          (_, ',') -> go (pos + 1) nextLine Start (pos + 1) [] malformed $! endCell
          (_, '\n') -> (endRow malformed, pos + 1, nextLine)
          (Start, '"') -> go (pos + 1) nextLine Quoted (pos + 1) pieces malformed cells
          (Start, _) | not isPadding -> continue Bare
          (Closed at, '"')
            | at == pos - 1 -> go (pos + 1) nextLine Quoted (pos + 1) (slice from pos : pieces) malformed cells
          (Closed _, _) | not isPadding -> go (pos + 1) nextLine state from pieces True cells
          _ -> continue state
      where
        char = BC.index text pos
        isPadding = char == ' ' || char == '\t' || char == '\r'
        nextLine = if char == '\n' then line + 1 else line
        continue next = go (pos + 1) nextLine next from pieces malformed cells
        endCell = cell : cells
          where
            !cell = if null pieces then lastPiece else B.concat (reverse (lastPiece : pieces))
            lastPiece = case state of
              Closed at -> slice from at
              _ -> slice from pos
        endRow faulty = Row {line = firstLine, cells = reverse endCell, malformed = faulty}
    slice from to = B.take (to - from) (B.drop from text)

-- --- Validation

data Column = Code | Name | Country | City | Lat | Lon | Venue | Size | Floor | Impressions | Hours | Tags
  deriving stock (Enum)

data Frame = Frame
  { code :: ByteString,
    name :: ByteString,
    country :: ByteString,
    city :: ByteString,
    lat :: Double,
    lon :: Double,
    venue :: ByteString,
    width :: Int,
    height :: Int,
    floorCents :: Int,
    weeklyImpressions :: Int,
    openHour :: Int,
    closeHour :: Int,
    tags :: [ByteString]
  }

-- | Each with the line of its row.
data RowError
  = -- | The number of cells found.
    WrongColumns Int Int
  | Malformed Int
  | Missing Int Column
  | Invalid Int Column ByteString
  | -- | The line of the first row with this code.
    Duplicate Int ByteString Int

-- | Collects the errors of all parts.
data Checked a = Valid a | Faulty [RowError]

instance Functor Checked where
  fmap f (Valid a) = Valid (f a)
  fmap _ (Faulty errors) = Faulty errors

instance Applicative Checked where
  pure = Valid
  Valid f <*> Valid a = Valid (f a)
  Valid _ <*> Faulty errors = Faulty errors
  Faulty errors <*> Valid _ = Faulty errors
  Faulty errors <*> Faulty more = Faulty (errors ++ more)

-- Parsers get a trimmed cell that isn't empty.

parseCode :: ByteString -> Maybe ByteString
parseCode cell = do
  digits <- B.stripPrefix "SCR-" code
  code <$ guard (B.length digits == 6 && BC.all isDigit digits)
  where
    code = BC.map toUpper cell

parseText :: ByteString -> Maybe ByteString
parseText = Just . BC.unwords . BC.words

oneOf :: HashSet ByteString -> ByteString -> Maybe ByteString
oneOf known value = value <$ guard (HashSet.member value known)

toSet :: Vector Text -> HashSet ByteString
toSet = HashSet.fromList . map T.encodeUtf8 . toList

countrySet, venueSet, tagSet :: HashSet ByteString
countrySet = toSet countries
venueSet = toSet venues
tagSet = toSet allTags

parseCountry :: ByteString -> Maybe ByteString
parseCountry cell = oneOf countrySet (if country == "UK" then "GB" else country)
  where
    country = BC.map toUpper cell

parseVenue :: ByteString -> Maybe ByteString
parseVenue = oneOf venueSet . BC.map (\c -> if c == ' ' || c == '-' then '_' else toLower c)

parseDecimal :: ByteString -> Maybe Double
parseDecimal cell = do
  guard (not (B.null digits) && BC.all isDigit fraction)
  pure (if negative then -size else size)
  where
    negative = "-" `B.isPrefixOf` cell
    (whole, rest) = BC.span isDigit (if negative then B.drop 1 cell else cell)
    fraction = if BC.any (`BC.elem` ".,") (B.take 1 rest) then B.drop 1 rest else rest
    digits = whole <> fraction
    places = B.length fraction
    size
      -- Both sides are exact, so the quotient is the nearest double.
      | B.length digits <= 15 = fromIntegral (number digits :: Int) / 10 ^ places
      | otherwise = fromRational (number digits % 10 ^ places)

number :: (Num a) => ByteString -> a
number = BC.foldl' (\n c -> n * 10 + fromIntegral (digitToInt c)) 0

parseDegrees :: Double -> ByteString -> Maybe Double
parseDegrees limit cell = do
  degrees <- parseDecimal cell
  degrees <$ guard (abs degrees <= limit)

parseCents :: ByteString -> Maybe Int
parseCents cell = do
  amount <- parseDecimal cell
  floor (amount * 100 + 0.5) <$ guard (amount > 0)

parseCount :: ByteString -> Maybe Int
parseCount = go 0 0
  where
    go :: Int -> Int -> ByteString -> Maybe Int
    go digits count cell = case BC.uncons cell of
      Nothing -> count <$ guard (digits > 0)
      Just (c, rest)
        | isDigit c -> if digits == 9 then Nothing else go (digits + 1) (count * 10 + digitToInt c) rest
        | c `BC.elem` " ,'" -> go digits count rest
        | otherwise -> Nothing

-- | Two parts around the first character of this kind.
parseBoth :: (Char -> Bool) -> (ByteString -> Maybe a) -> ByteString -> Maybe (a, a)
parseBoth isBetween parse cell = (,) <$> parse left <*> parse (B.drop 1 right)
  where
    (left, right) = BC.break isBetween cell

parseSize :: ByteString -> Maybe (Int, Int)
parseSize = parseBoth (\c -> c == 'x' || c == 'X') parseCount

parseHours :: ByteString -> Maybe (Int, Int)
parseHours "24h" = Just (0, 24)
parseHours cell = do
  (open, close) <- parseBoth (== '-') parseHour cell
  (open, close) <$ guard (open < close && close <= 24)
  where
    parseHour text = parseCount (fromMaybe text (B.stripSuffix ":00" text))

parseTags :: ByteString -> Maybe [ByteString]
parseTags cell = Set.toAscList . Set.fromList <$> traverse (oneOf tagSet) tags
  where
    tags = filter (not . B.null) (map (BC.map toLower . BC.strip) (BC.split '|' cell))

normalise :: Row -> Checked Frame
normalise Row {line, cells, malformed}
  | malformed = Faulty [Malformed line]
  | [code, name, country, city, lat, lon, venue, size, price, impressions, hours, tags] <- cells =
      makeFrame
        <$> check Code parseCode code
        <*> check Name parseText name
        <*> check Country parseCountry country
        <*> check City parseText city
        <*> check Lat (parseDegrees 90) lat
        <*> check Lon (parseDegrees 180) lon
        <*> check Venue parseVenue venue
        <*> check Size parseSize size
        <*> check Floor parseCents price
        <*> check Impressions parseCount impressions
        <*> check Hours parseHours hours
        <*> if BC.all isSpace tags then pure [] else check Tags parseTags tags
  | otherwise = Faulty [WrongColumns line (length cells)]
  where
    check :: Column -> (ByteString -> Maybe a) -> ByteString -> Checked a
    check column parse cell
      | B.null text = Faulty [Missing line column]
      | otherwise = maybe (Faulty [Invalid line column text]) Valid (parse text)
      where
        text = BC.strip cell
    makeFrame code name country city lat lon venue (width, height) floorCents weeklyImpressions (openHour, closeHour) =
      Frame code name country city lat lon venue width height floorCents weeklyImpressions openHour closeHour

-- | Both lists are in reverse.
data Progress = Progress {lineOf :: HashMap ByteString Int, frames :: [Frame], errors :: [RowError]}

-- | The valid frames and everything that is wrong with the rest, both in the order of the text.
ingest :: ByteString -> ([Frame], [RowError])
ingest text = (reverse done.frames, reverse done.errors)
  where
    done = foldl' addRow Progress {lineOf = HashMap.empty, frames = [], errors = []} (readRows text)
    addRow Progress {lineOf, frames, errors} row = case normalise row of
      Faulty found -> Progress {lineOf, frames, errors = foldl' (flip (:)) errors found}
      Valid frame -> case HashMap.lookup frame.code lineOf of
        Just firstLine -> Progress {lineOf, frames, errors = Duplicate row.line frame.code firstLine : errors}
        Nothing -> Progress {lineOf = HashMap.insert frame.code row.line lineOf, frames = frame : frames, errors}

-- --- The feed

data Feed = Feed
  { text :: ByteString,
    -- | Where each frame's first row starts.
    starts :: U.Vector Int
  }
  deriving stock (Generic)

instance NFData Feed

-- | By column.
invalid :: [Text]
invalid =
  [ "SCR-12A4", " ", "XX", " ", "91.5", "n/a",
    "billboard", "1080*1920", "-1.50", "12k", "22:00-06:00", "food|disco"
  ]

pick :: [a] -> State Rng a
pick from = (from !!) <$> below (length from)

-- | The units as a decimal number with that many places.
decimal :: Int -> Text -> Int -> Text
decimal places point units = T.concat [sign, T.dropEnd places digits, point, T.takeEnd places digits]
  where
    sign = if units < 0 then "-" else ""
    digits = T.justifyRight (places + 1) '0' (T.show (abs units))

thousands :: Text -> Int -> Text
thousands separator n
  | n < 1000 = T.show n
  | otherwise = T.show (n `quot` 1000) <> separator <> T.justifyRight 3 '0' (T.show (n `rem` 1000))

messyName :: Screen -> Int -> Text
messyName s style
  | style < 2 = s.name <> ", \"The " <> s.city <> "\" side"
  | style == 2 = s.name <> "   rear"
  | style == 3 = s.name <> "\nLevel 2"
  | otherwise = s.name

messyVenue :: Text -> Int -> Text
messyVenue venue = \case
  0 -> T.toUpper venue
  1 -> T.replace "_" " " venue
  2 -> T.replace "_" "-" venue
  _ -> venue

messyHours :: Int -> Int -> Bool -> Text
messyHours open close short
  | not short = T.justifyRight 2 '0' (T.show open) <> ":00-" <> T.show close <> ":00"
  | open == 0 = "24h"
  | otherwise = T.show open <> "-" <> T.show close

writeValues :: Screen -> State Rng [Text]
writeValues s = do
  lower <- (== 0) <$> below 10
  point <- pick [",", ".", "."]
  name <- messyName s <$> below 20
  venue <- messyVenue s.venue <$> below 4
  times <- pick ["x", " X "]
  separator <- pick ["", ",", " ", "'"]
  hours <- messyHours s.openHour s.closeHour . (== 0) <$> below 2
  bar <- pick ["|", " | "]
  let cased = if lower then T.toLower else id
      micro degrees = decimal 6 point (floor (degrees * 1e6 + 0.5))
  pure
    [ cased s.code, name, cased (if s.country == "GB" then "UK" else s.country), s.city, micro s.lat, micro s.lon,
      venue, T.show s.width <> times <> T.show s.height, decimal 2 point s.floorCents,
      thousands separator s.weeklyImpressions, hours, T.intercalate bar s.tags
    ]

writeCell :: Text -> Text -> State Rng Text
writeCell wrong value = do
  fault <- below 300
  if fault == 0 then pure "" else dress (if fault == 1 then wrong else value) <$> below 20
  where
    dress cell style
      | style == 1 || style == 2 = "  " <> quoted <> " "
      | otherwise = quoted
      where
        quoted
          | style < 2 || T.any (`T.elem` ",\"\n") cell = "\"" <> T.replace "\"" "\"\"" cell <> "\""
          | otherwise = cell

writeRow :: Screen -> State Rng Text
writeRow s = do
  cells <- writeValues s >>= zipWithM writeCell invalid
  fault <- below 400
  end <- pick ["\n", "\r\n", "\r\n"]
  let faulty = case fault of
        0 -> init cells
        1 -> cells ++ ["x"]
        2 -> take 1 cells ++ ["\"Old\" Town Hall"] ++ drop 2 cells
        _ -> cells
  pure (T.intercalate "," faulty <> end)

-- | The frame's row, sometimes with an earlier row again or a blank line behind it.
writeFrame :: Vector Screen -> Int -> Screen -> State Rng ByteString
writeFrame pool n screen = do
  row <- writeRow screen
  repeats <- (== 0) <$> below 25
  repeated <- if repeats then below (n + 1) >>= writeRow . (pool !) else pure ""
  pause <- (== 0) <$> below 50
  blank <- if pause then pick ["\n", "  \r\n"] else pure ""
  pure (T.encodeUtf8 (T.concat [row, repeated, blank]))

makeFeed :: Feed
makeFeed =
  Feed
    { text = B.concat (V.toList frames ++ ["SCR-999999,\"Harbour Street 1"]),
      starts = U.prescanl' (+) 0 (U.convert (V.map B.length frames))
    }
  where
    pool = makePool 20_000 2
    frames = evalState (V.imapM (writeFrame pool) pool) (newRng 77)

-- --- Hashing

hashFrame :: Hash -> (Int, Frame) -> Hash
hashFrame hash (n, f)
  | n `rem` 8 == 0 = foldl' addBytes numbers ([f.code, f.name, f.country, f.city, f.venue] ++ f.tags)
  | otherwise = numbers
  where
    numbers = foldl' addInt (hash `addFloat` f.lat `addFloat` f.lon) counts
    counts = [f.width, f.height, f.floorCents, f.weeklyImpressions, f.openHour, f.closeHour, length f.tags]

hashError :: Hash -> RowError -> Hash
hashError hash = \case
  WrongColumns line found -> foldl' addInt hash [0, line, found]
  Malformed line -> foldl' addInt hash [1, line]
  Missing line column -> foldl' addInt hash [2, line, fromEnum column]
  Invalid line column text -> foldl' addInt hash [3, line, fromEnum column] `addBytes` text
  Duplicate line code firstLine -> foldl' addInt hash [4, line] `addBytes` code `addInt` firstLine

hashIngested :: ByteString -> Hash
hashIngested text = foldl' hashError (hashedFrames `addInt` length errors) errors
  where
    (frames, errors) = ingest text
    hashedFrames = foldl' hashFrame (newHash `addInt` length frames) (zip [0 ..] frames)

main :: IO ()
main = do
  feed <- prepared makeFeed
  run $ \i -> do
    Feed {text, starts} <- opaque feed
    let skipped = evalState (below 5000) (newRng (fromIntegral i))
    pure (hashValue (hashIngested (B.drop (starts U.! skipped) text)))
