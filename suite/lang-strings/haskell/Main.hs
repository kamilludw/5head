module Main (main) where

import Control.Monad (replicateM)
import Control.Monad.State.Strict (State, evalState)
import Data.ByteString qualified as B
import Data.Char (isAsciiLower, isAsciiUpper, toLower, toUpper)
import Data.List (sortOn)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding (encodeUtf8)
import Data.Vector (Vector, (!))
import Data.Vector qualified as V
import Data.Word (Word32)
import Lib

textCount, lineCount :: Int
textCount = 5
lineCount = 8000

nameWords, cities, regions, asciiWords, latinWords, emoji, tagWords, replacements, messageWords :: Vector Text
nameWords =
  V.fromList
    [ "HARBOUR", "station", "mARKET", "café", "Straße", "été", "garden", "QUEEN", "north", "bRidge", "Ærø", "MILL",
      "señora", "church", "KÖNIG", "arcade", "über", "terminal", "EAST", "øst", "platform", "Tower", "lÅNG", "exit"
    ]
cities =
  V.fromList
    [ "Barcor", "Dunel", "Fengar", "Holing", "Jorkir", "Lunmar",
      "Noros", "Pelquin", "Rossund", "Torul", "Verwick", "Yarzel"
    ]
regions = V.fromList ["North", "East", "South", "West", "Central", "Coast", "Hills", "Islands"]
asciiWords =
  V.fromList
    [ "the", "screen", "shows", "new", "offers", "every", "morning", "and", "news", "at",
      "night", "before", "trains", "leave", "for", "city", "centre", "with", "fresh", "coffee",
      "near", "platform", "open", "until", "late", "weekend", "tickets", "from", "today", "only"
    ]
latinWords =
  V.fromList
    ["café", "crème", "brûlée", "smørrebrød", "naïve", "garçon", "señor", "für", "grün", "größe", "dès", "à"]
emoji = V.fromList ["🎉", "🚆", "☕", "🎬", "🍕", "👍🏽"]
tagWords =
  V.fromList
    ["24h", "indoor", "outdoor", "transit", "premium", "food", "night", "tourist", "corner", "roadside"]
replacements = V.fromList ["big", "très", "evening", "🌙", "x", "fjord"]
messageWords = asciiWords <> latinWords

pick :: Vector a -> State Rng a
pick from = (from !) <$> below (V.length from)

makeMessage :: State Rng Text
makeMessage = do
  count <- (10 +) <$> below 12
  T.stripEnd . T.concat <$> replicateM count (word >>= spaced)
  where
    word =
      below 12 >>= \case
        0 -> pick emoji
        kind | kind <= 3 -> pick latinWords
        _ -> pick asciiWords
    spaced text = (\n -> text <> (if n == 0 then "  " else " ")) <$> below 6

makeLine :: Int -> State Rng Text
makeLine n = do
  code <- (\extra -> "SCR-" <> T.show (n * 7 + extra)) <$> below 7
  nameCount <- (2 +) <$> below 4
  name <- T.unwords <$> replicateM nameCount (pick nameWords)
  city <- pick cities
  region <- pick regions
  message <- makeMessage
  tagCount <- below 6
  tags <- T.intercalate ", " <$> replicateM tagCount (pick tagWords)
  T.intercalate ";" <$> mapM surround [code, name, city <> ", " <> region, message, tags]
  where
    surround field = do
      before <- below 3
      after <- below 3
      pure (T.replicate before " " <> field <> T.replicate after " ")

makeText :: Word32 -> Text
makeText seed = T.intercalate "\n" (evalState (mapM makeLine [0 .. lineCount - 1]) (newRng seed))

data Row = Row {city :: Text, region :: Text, code :: Text, text :: Text, hasWord :: Bool}

-- | Only ASCII letters change.
titleCase :: Text -> Text
titleCase = snd . T.mapAccumL (\startsWord char -> (char == ' ', if startsWord then upper char else lower char)) True
  where
    upper char = if isAsciiLower char then toUpper char else char
    lower char = if isAsciiUpper char then toLower char else char

-- | The limit is in code points.
truncated :: Int -> Text -> Text
truncated limit text
  | T.null rest = text
  | otherwise = kept <> "…"
  where
    (kept, rest) = T.splitAt limit text

splitTrimmed :: Char -> Text -> [Text]
splitTrimmed separator = map T.strip . T.split (== separator)

data Edit = Edit {word :: Text, replacement :: Text, limit :: Int}

tidyMessage :: Edit -> Text -> Text
tidyMessage edit = truncated edit.limit . T.unwords . reverse . T.words . T.replace edit.word edit.replacement

tidyLine :: Edit -> Text -> Row
tidyLine edit line = case splitTrimmed ';' line of
  [longCode, name, place, message, tags] -> Row {city, region = T.strip (T.drop 1 rest), code, text, hasWord}
    where
      code = T.justifyRight 8 '0' (T.drop 4 longCode)
      (city, rest) = T.breakOn "," place
      hasWord = edit.word `T.isInfixOf` message
      tidyTags = T.intercalate "|" (splitTrimmed ',' tags)
      text = T.intercalate ";" [code, T.justifyLeft 32 ' ' (titleCase name), tidyMessage edit message, tidyTags]
  _ -> error "a line has five fields"

-- | The rows, with a heading before the first of each place.
withHeadings :: [Row] -> [Text]
withHeadings rows = concat (zipWith lines' (Nothing : map (Just . place) rows) rows)
  where
    place row = (row.city, row.region)
    lines' before row
      | before == Just (place row) = [row.text]
      | otherwise = ["# " <> row.region <> "/" <> row.city, row.text]

iteration :: Vector Text -> Int -> Word32
iteration texts i = hashValue (if i `rem` 8 == 7 then addBytes counted output else addInt counted (B.length output))
  where
    (input, edit) = evalState ((,) <$> pick texts <*> drawEdit) (newRng (fromIntegral i))
    drawEdit = Edit <$> pick messageWords <*> pick replacements <*> ((30 +) <$> below 60)
    rows = map (tidyLine edit) (T.lines input)
    sorted = sortOn (\row -> (row.city, row.region, row.code)) rows
    output = encodeUtf8 (T.intercalate "\n" (withHeadings sorted))
    counted = newHash `addInt` T.count edit.word input `addInt` length (filter (.hasWord) rows)

main :: IO ()
main = do
  setup <- prepared (V.generate textCount (makeText . (+ 1) . fromIntegral))
  run $ \i -> do
    texts <- opaque setup
    pure (iteration texts i)
