module Main (main) where

import Control.Monad (foldM, when)
import Control.Monad.ST (ST, runST)
import Control.Monad.State.Strict (State, evalState)
import Data.Bifunctor (first)
import Data.ByteString (ByteString)
import Data.ByteString qualified as B
import Data.ByteString.Char8 qualified as BC
import Data.Char (digitToInt, isDigit)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding (encodeUtf8)
import Data.Vector (Vector, (!))
import Data.Vector qualified as V
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable (STVector)
import Data.Vector.Unboxed.Mutable qualified as M
import Data.Word (Word32)
import Lib
import Lib.Pool

lineCount, linesPerRound, logged :: Int
lineCount = 100_000
linesPerRound = 80_000
logged = 20

data Field = Code | Size | Hours | Floor | Position | Venue
  deriving stock (Enum, Show)

data Record = Record
  { number :: Int,
    width :: Int,
    height :: Int,
    -- | Minutes after midnight.
    opens :: Int,
    closes :: Int,
    floorCents :: Int,
    -- | In 1/10,000 degree.
    latitude :: Int,
    longitude :: Int,
    venue :: Int
  }

-- | What is wrong with a value; which field it belongs to is known one level up.
data ValueError
  = Missing
  | Malformed ByteString
  | OutOfRange {value :: Int, least :: Int, most :: Int}
  | Unknown ByteString

data FieldError = FieldError {field :: Field, cause :: ValueError}

type Parsed = Either ValueError

describe :: FieldError -> Text
describe wrong = T.toLower (T.show wrong.field) <> ": " <> describeCause wrong.cause

describeCause :: ValueError -> Text
describeCause = \case
  Missing -> "missing"
  Malformed text -> "cannot read " <> T.show text
  OutOfRange {value, least, most} -> T.show value <> " is not between " <> T.show least <> " and " <> T.show most
  Unknown text -> "unknown name " <> T.show text

required :: Field -> [ByteString] -> Parsed ByteString
required field fields = case drop (fromEnum field) fields of
  text : _ | not (B.null text) -> Right text
  _ -> Left Missing

within :: Int -> Int -> Int -> Parsed Int
within least most value
  | value < least || value > most = Left OutOfRange {value, least, most}
  | otherwise = Right value

cut :: Char -> ByteString -> Parsed (ByteString, ByteString)
cut separator text = case BC.elemIndex separator text of
  Nothing -> Left (Malformed text)
  Just at -> Right (B.take at text, B.drop (at + 1) text)

parseDigits :: ByteString -> Parsed Int
parseDigits text
  | B.null text || B.length text > 9 || not (BC.all isDigit text) = Left (Malformed text)
  | otherwise = Right $! BC.foldl' (\value digit -> value * 10 + digitToInt digit) 0 text

-- | The value in units of the last decimal: @one@ is 10 to the power of @decimals@.
parseDecimal :: Int -> Int -> ByteString -> Parsed Int
parseDecimal decimals one text = do
  (whole, fraction) <- cut '.' unsigned
  when (B.length fraction /= decimals) $ Left (Malformed text)
  units <- parseDigits whole
  rest <- parseDigits fraction
  pure $! sign * (units * one + rest)
  where
    (sign, unsigned) = maybe (1, text) (-1,) (B.stripPrefix "-" text)

parseCode :: ByteString -> Parsed Int
parseCode text = maybe (Left (Malformed text)) Right (B.stripPrefix "SCR-" text) >>= parseDigits >>= within 1 999_999

parseDimension :: ByteString -> Parsed Int
parseDimension text = parseDigits text >>= within 1 16_384

parseSize :: ByteString -> Parsed (Int, Int)
parseSize text = do
  (before, after) <- cut 'x' text
  (,) <$> parseDimension before <*> parseDimension after

parsePart :: Int -> ByteString -> Parsed Int
parsePart most text = parseDigits text >>= within 0 most

parseTime :: ByteString -> Parsed Int
parseTime text = do
  (before, after) <- cut ':' text
  hour <- parsePart 24 before
  minute <- parsePart 59 after
  pure $! hour * 60 + minute

parseHours :: ByteString -> Parsed (Int, Int)
parseHours text = do
  (from, to) <- cut '-' text
  opens <- parseTime from
  closes <- parseTime to >>= within (opens + 1) 1440
  pure (opens, closes)

parseMoney :: ByteString -> Parsed Int
parseMoney text = parseDecimal 2 100 text >>= within 1 100_000

parseDegrees :: Int -> ByteString -> Parsed Int
parseDegrees most text = parseDecimal 4 10_000 text >>= within (-(most * 10_000)) (most * 10_000)

parsePosition :: ByteString -> Parsed (Int, Int)
parsePosition text = do
  (before, after) <- cut ',' text
  (,) <$> parseDegrees 90 before <*> parseDegrees 180 after

parseVenue :: ByteString -> Parsed Int
parseVenue text = maybe (Left (Unknown text)) Right (V.elemIndex text venueNames)

venueNames :: Vector ByteString
venueNames = V.map encodeUtf8 venues

parseField :: Field -> (ByteString -> Parsed a) -> [ByteString] -> Either FieldError a
parseField field parse fields = first (FieldError field) (required field fields >>= parse)

parseRecord :: ByteString -> Either FieldError Record
parseRecord line = do
  let fields = BC.split ';' line
  number <- parseField Code parseCode fields
  (width, height) <- parseField Size parseSize fields
  (opens, closes) <- parseField Hours parseHours fields
  floorCents <- parseField Floor parseMoney fields
  (latitude, longitude) <- parseField Position parsePosition fields
  venue <- parseField Venue parseVenue fields
  pure Record {number, width, height, opens, closes, floorCents, latitude, longitude, venue}

padded :: Int -> Int -> Text
padded size n = T.justifyRight size '0' (T.show n)

formatDegrees :: Double -> Text
formatDegrees degrees = (if scaled < 0 then "-" else "") <> T.show whole <> "." <> padded 4 fraction
  where
    scaled = floor (degrees * 10_000 + 0.5) :: Int
    (whole, fraction) = abs scaled `quotRem` 10_000

-- | Changes the text of one field.
edit :: Field -> (Text -> Text) -> [Text] -> [Text]
edit field change fields = [if i == fromEnum field then change text else text | (i, text) <- zip [0 ..] fields]

makeLine :: Screen -> State Rng ByteString
makeLine s = do
  opens <- (\quarter -> padded 2 s.openHour <> ":" <> padded 2 (15 * quarter)) <$> below 4
  let fields =
        [ s.code,
          T.show s.width <> "x" <> T.show s.height,
          opens <> "-" <> closes,
          T.show (s.floorCents `quot` 100) <> "." <> padded 2 (s.floorCents `rem` 100),
          formatDegrees s.lat <> "," <> longitude,
          s.venue
        ]
  bad <- (< 3) <$> below 10
  encodeUtf8 . T.intercalate ";" <$> if bad then damage opens fields else pure fields
  where
    closes = padded 2 s.closeHour <> ":00"
    longitude = formatDegrees s.lon

    damage :: Text -> [Text] -> State Rng [Text]
    damage opens fields =
      below 11 >>= \case
        0 -> (\count -> take (1 + count) fields) <$> below 5
        1 -> (\field -> edit (toEnum field) (const "") fields) <$> below 6
        5 -> replaced Size . (\n -> T.show (20_000 + n) <> "x" <> T.show s.height) <$> below 10_000
        6 -> replaced Hours . (\n -> T.show (25 + n) <> ":00-" <> closes) <$> below 75
        7 -> pure (replaced Hours (opens <> "-00:00"))
        8 -> do
          whole <- (90 +) <$> below 10
          fraction <- (1 +) <$> below 9999
          pure (replaced Position (T.show whole <> "." <> padded 4 fraction <> "," <> longitude))
        9 -> replaced Venue . (V.fromList ["kiosk", "library", "museum", "harbour"] !) <$> below 4
        10 -> pure (replaced Floor "0.00")
        _ -> do
          field <- below 6
          at <- below (T.length (fields !! field))
          pure (edit (toEnum field) (\text -> T.take at text <> "#" <> T.drop (at + 1) text) fields)
      where
        replaced field text = edit field (const text) fields

hashRecord :: Hash -> Record -> Hash
hashRecord hash r =
  foldl' addInt hash [r.number, r.width, r.height, r.opens, r.closes, r.floorCents, r.latitude, r.longitude, r.venue]

kindCount, fieldCount :: Int
kindCount = 4
fieldCount = 6

kindOf :: ValueError -> Int
kindOf = \case
  Missing -> 0
  Malformed _ -> 1
  OutOfRange {} -> 2
  Unknown _ -> 3

-- | Its kind and what it carries.
hashCause :: Hash -> ValueError -> Hash
hashCause hash cause = case cause of
  Missing -> tagged
  Malformed text -> addBytes tagged text
  OutOfRange {value} -> addInt tagged value
  Unknown text -> addBytes tagged text
  where
    tagged = addInt hash (kindOf cause)

data Progress = Progress {hash :: Hash, written :: Int}

iteration :: Vector ByteString -> Word32 -> Word32
iteration input seed = runST $ do
  counts <- M.replicate (kindCount * fieldCount) 0
  done <- foldM (parseLine counts) (Progress newHash 0) [0 .. linesPerRound - 1]
  hashValue . U.foldl' addInt done.hash <$> U.freeze counts
  where
    start = evalState (below lineCount) (newRng seed)

    parseLine :: STVector s Int -> Progress -> Int -> ST s Progress
    parseLine counts before n = case parseRecord (input ! ((start + n) `rem` lineCount)) of
      Right record -> pure $! Progress (hashRecord before.hash record) before.written
      Left wrong -> do
        let hash = hashCause before.hash wrong.cause `addInt` fromEnum wrong.field
        M.modify counts (+ 1) (kindOf wrong.cause * fieldCount + fromEnum wrong.field)
        pure $!
          if before.written < logged
            then Progress (addString hash ("line " <> T.show n <> ": " <> describe wrong)) (before.written + 1)
            else Progress hash before.written

main :: IO ()
main = do
  input <- prepared (evalState (V.mapM makeLine (makePool lineCount 9)) (newRng 10))
  run $ \i -> do
    everyLine <- opaque input
    pure (iteration everyLine (fromIntegral i))
