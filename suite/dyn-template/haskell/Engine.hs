module Engine (Value (..), Node, parse, render) where

import Control.Monad (when)
import Control.Monad.State.Strict (StateT, evalStateT, gets, put)
import Control.Monad.Trans.Class (lift)
import Data.ByteString.Builder (Builder)
import Data.Foldable (asum, foldlM)
import Data.HashMap.Strict (HashMap)
import Data.HashMap.Strict qualified as HashMap
import Data.List.NonEmpty (NonEmpty (..))
import Data.List.NonEmpty qualified as NonEmpty
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding (encodeUtf8Builder)
import Data.Text.Read (decimal)
import Data.Vector (Vector, (!))
import Data.Vector qualified as V

data Value = String Text | Number Int | Flag Bool | List [Value] | Object (HashMap Text Value)

type Path = NonEmpty Text

data DateFormat = Day | Time | Iso

data Filter = Upper | Money Text | Pad Int | Date DateFormat

data Node = Literal Text | Output Path [Filter] | Each Path [Node] | If Path [Node] [Node]

-- Parsing

-- | The state is what is left of the source.
type Parser = StateT Text (Either Text)

parse :: Text -> Either Text [Node]
parse source =
  evalStateT block source >>= \case
    (nodes, "") -> Right nodes
    (_, end) -> Left (T.concat ["unexpected {{", end, "}}"])

-- | Reads up to an @else@ or closing tag and returns that tag, or "" at the end of the source.
block :: Parser ([Node], Text)
block = do
  (text, tagAndRest) <- gets (T.breakOn "{{")
  let literal = [Literal text | not (T.null text)]
  if T.null tagAndRest
    then (literal, "") <$ put ""
    else do
      let (inside, rest) = T.breakOn "}}" (T.drop 2 tagAndRest)
          tag = T.strip inside
      when (T.null rest) $ failWith ["unclosed tag before ", tagAndRest]
      put (T.drop 2 rest)
      if tag == "else" || "/" `T.isPrefixOf` tag
        then pure (literal, tag)
        else do
          node <- opened tag
          (nodes, end) <- block
          pure (literal ++ node : nodes, end)

-- | The node that starts with this tag.
opened :: Text -> Parser Node
opened tag
  | Just path <- T.stripPrefix "#each " tag = Each <$> parsePath path <*> blockUntil "/each"
  | Just path <- T.stripPrefix "#if " tag = do
      condition <- parsePath path
      (yes, end) <- block
      case end of
        "/if" -> pure (If condition yes [])
        "else" -> If condition yes <$> blockUntil "/if"
        _ -> failWith ["expected {{/if}}, found {{", end, "}}"]
  | otherwise = case T.splitOn "|" tag of
      path : filters -> Output <$> parsePath path <*> mapM parseFilter filters
      [] -> failWith ["empty tag"]

blockUntil :: Text -> Parser [Node]
blockUntil closing = do
  (nodes, end) <- block
  when (end /= closing) $ failWith ["expected {{", closing, "}}, found {{", end, "}}"]
  pure nodes

parsePath :: Text -> Parser Path
parsePath text = case T.splitOn "." (T.strip text) of
  first : names | "" `notElem` first : names, not ("#" `T.isPrefixOf` first) -> pure (first :| names)
  _ -> failWith ["bad path: ", text]

parseFilter :: Text -> Parser Filter
parseFilter text = case T.drop 1 <$> T.breakOn ":" (T.strip text) of
  ("upper", _) -> pure Upper
  ("money", currency) -> pure (Money currency)
  ("pad", width) | Right (n, "") <- decimal width -> pure (Pad n)
  ("date", "day") -> pure (Date Day)
  ("date", "time") -> pure (Date Time)
  ("date", "iso") -> pure (Date Iso)
  _ -> failWith ["bad filter: ", text]

failWith :: [Text] -> Parser a
failWith = lift . Left . T.concat

-- Rendering

-- | Takes the scopes from the innermost to the outermost: a scope hides the names of those after it.
render :: [Node] -> NonEmpty Value -> Builder
render nodes scopes = foldMap (renderNode scopes) nodes

renderNode :: NonEmpty Value -> Node -> Builder
renderNode scopes = \case
  Literal text -> encodeUtf8Builder text
  Output path filters -> maybe mempty (escaped . textOf . applyAll filters) (lookUp scopes path)
  Each path body -> case lookUp scopes path of
    Just (List items) -> foldMap (\item -> render body (NonEmpty.cons item scopes)) items
    _ -> mempty
  If path yes no -> render (if maybe False isTrue (lookUp scopes path) then yes else no) scopes
  where
    applyAll filters value = foldl' (flip applyFilter) value filters

lookUp :: NonEmpty Value -> Path -> Maybe Value
lookUp scopes (first :| names) = resolved >>= \value -> foldlM (flip member) value names
  where
    resolved
      | first == "this" = Just (NonEmpty.head scopes)
      | otherwise = asum (NonEmpty.map (member first) scopes)

member :: Text -> Value -> Maybe Value
member name = \case
  Object members -> HashMap.lookup name members
  _ -> Nothing

isTrue :: Value -> Bool
isTrue = \case
  String text -> not (T.null text)
  Number n -> n /= 0
  Flag flag -> flag
  List items -> not (null items)
  Object _ -> True

textOf :: Value -> Text
textOf = \case
  String text -> text
  Number n -> T.show n
  Flag flag -> if flag then "true" else "false"
  List _ -> ""
  Object _ -> ""

applyFilter :: Filter -> Value -> Value
applyFilter wanted value = String $ case (wanted, value) of
  (Upper, _) -> T.toUpper (textOf value)
  (Pad width, _) -> T.justifyRight width '0' (textOf value)
  (Money currency, Number cents) -> formatMoney currency cents
  (Date format, Number at) -> formatDate format at
  _ -> ""

twoDigits :: Int -> Text
twoDigits = T.justifyRight 2 '0' . T.show

formatMoney :: Text -> Int -> Text
formatMoney currency cents = T.concat [sign, symbol, grouped, ".", twoDigits rest]
  where
    grouped = T.intercalate "," (first : T.chunksOf 3 others)
    sign = if cents < 0 then "-" else ""
    symbol = case currency of
      "EUR" -> "€"
      "GBP" -> "£"
      _ -> currency <> " "
    (whole, rest) = abs cents `quotRem` 100
    digits = T.show whole
    (first, others) = T.splitAt ((T.length digits - 1) `rem` 3 + 1) digits

weekdays, months :: Vector Text
weekdays = V.fromList ["Thu", "Fri", "Sat", "Sun", "Mon", "Tue", "Wed"]
months = V.fromList ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

formatDate :: DateFormat -> Int -> Text
formatDate format epochSeconds = case format of
  Time -> T.concat [twoDigits (minutes `quot` 60 `rem` 24), ":", twoDigits (minutes `rem` 60)]
  Iso -> T.concat [T.show year, "-", twoDigits month, "-", twoDigits day]
  Day -> T.unwords [weekdays ! (days `rem` 7), T.show day, months ! (month - 1)]
  where
    minutes = epochSeconds `quot` 60
    days = minutes `quot` 1440
    (year, month, day) = civilDate days

-- | Days since 1970 to a Gregorian year, month and day, counting years from 1 March so that the leap day comes last.
civilDate :: Int -> (Int, Int, Int)
civilDate days = if m < 10 then (year, m + 3, day) else (year + 1, m - 9, day)
  where
    (era, dayOfEra) = (days + 719_468) `quotRem` 146_097
    leapDays = dayOfEra `quot` 1460 - dayOfEra `quot` 36_524 + dayOfEra `quot` 146_096
    yearOfEra = (dayOfEra - leapDays) `quot` 365
    dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra `quot` 4 - yearOfEra `quot` 100)
    m = (5 * dayOfYear + 2) `quot` 153
    day = dayOfYear - (153 * m + 2) `quot` 5 + 1
    year = era * 400 + yearOfEra

-- | Copies the runs between the characters it replaces.
escaped :: Text -> Builder
escaped text = case T.uncons special of
  Nothing -> encodeUtf8Builder plain
  Just (char, rest) -> encodeUtf8Builder plain <> entityOf char <> escaped rest
  where
    (plain, special) = T.break (`elem` ['&', '<', '>', '"', '\'']) text

entityOf :: Char -> Builder
entityOf = \case
  '&' -> "&amp;"
  '<' -> "&lt;"
  '>' -> "&gt;"
  '"' -> "&quot;"
  _ -> "&#39;"
