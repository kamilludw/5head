module Main (main) where

import Control.Monad (foldM, replicateM, when)
import Control.Monad.State.Strict (State, StateT, evalState, evalStateT, gets, lift, modify')
import Data.Bits (testBit)
import Data.Char (digitToInt, isAsciiLower, isDigit)
import Data.List (intersperse)
import Data.List.NonEmpty (NonEmpty (..))
import Data.List.NonEmpty qualified as NonEmpty
import Data.Maybe (isJust)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Lazy qualified as Lazy
import Data.Text.Lazy.Builder (Builder)
import Data.Text.Lazy.Builder qualified as Builder
import Data.Text.Lazy.Builder.Int (decimal)
import Data.Vector (Vector, (!))
import Data.Vector qualified as V
import Lib
import Lib.Pool

rules, maxNumber :: Int
rules = 120
maxNumber = 1_000_000_000

data ErrorKind
  = UnexpectedCharacter
  | UnterminatedString
  | NumberTooLarge
  | UnexpectedToken
  | UnknownField
  | UnknownCategory
  | TypeMismatch
  deriving stock (Enum)

data RuleError = RuleError {kind :: ErrorKind, at :: Int}

data Token = Word Text | Symbol Text | Quoted Text | Number Int | End

data Located = Located {token :: Token, at :: Int}

data TextField = Country | City | Venue

data NumberField = Floor | Impressions | Open | Close | Width | Height

data Comparison = Less | AtMost | Greater | AtLeast | Equal | NotEqual

data Operator = Plus | Minus | Times

data Sum = Constant Int | Field NumberField | Arithmetic Operator Sum Sum

data Rule
  = Always Bool
  | All [Rule]
  | Any [Rule]
  | Not Rule
  | Compare Comparison Sum Sum
  | Between Sum Int Int
  | Is TextField Text
  | OneOf TextField [Text]
  | HasTag Text
  | Blocks Int

-- Fields and operators

parseTextField :: Text -> Maybe TextField
parseTextField = \case
  "country" -> Just Country
  "city" -> Just City
  "venue" -> Just Venue
  _ -> Nothing

textFieldName :: TextField -> Builder
textFieldName = \case
  Country -> "country"
  City -> "city"
  Venue -> "venue"

readText :: TextField -> Screen -> Text
readText field screen = case field of
  Country -> screen.country
  City -> screen.city
  Venue -> screen.venue

parseNumberField :: Text -> Maybe NumberField
parseNumberField = \case
  "floor" -> Just Floor
  "impressions" -> Just Impressions
  "open" -> Just Open
  "close" -> Just Close
  "width" -> Just Width
  "height" -> Just Height
  _ -> Nothing

numberFieldName :: NumberField -> Builder
numberFieldName = \case
  Floor -> "floor"
  Impressions -> "impressions"
  Open -> "open"
  Close -> "close"
  Width -> "width"
  Height -> "height"

readNumber :: NumberField -> Screen -> Int
readNumber field screen = case field of
  Floor -> screen.floorCents
  Impressions -> screen.weeklyImpressions
  Open -> screen.openHour
  Close -> screen.closeHour
  Width -> screen.width
  Height -> screen.height

parseComparison :: Text -> Maybe Comparison
parseComparison = \case
  "<" -> Just Less
  "<=" -> Just AtMost
  ">" -> Just Greater
  ">=" -> Just AtLeast
  "==" -> Just Equal
  "!=" -> Just NotEqual
  _ -> Nothing

comparisonSymbol :: Comparison -> Builder
comparisonSymbol = \case
  Less -> "<"
  AtMost -> "<="
  Greater -> ">"
  AtLeast -> ">="
  Equal -> "=="
  NotEqual -> "!="

holds :: Comparison -> Int -> Int -> Bool
holds = \case
  Less -> (<)
  AtMost -> (<=)
  Greater -> (>)
  AtLeast -> (>=)
  Equal -> (==)
  NotEqual -> (/=)

negated :: Comparison -> Comparison
negated = \case
  Less -> AtLeast
  AtMost -> Greater
  Greater -> AtMost
  AtLeast -> Less
  Equal -> NotEqual
  NotEqual -> Equal

mirrored :: Comparison -> Comparison
mirrored = \case
  Less -> Greater
  AtMost -> AtLeast
  Greater -> Less
  AtLeast -> AtMost
  symmetric -> symmetric

apply :: Operator -> Int -> Int -> Int
apply = \case
  Plus -> (+)
  Minus -> (-)
  Times -> (*)

-- Lexer

-- | Every token with its position, and 'End' at the end.
tokenise :: Text -> Either RuleError (NonEmpty Located)
tokenise = go 0
  where
    go :: Int -> Text -> Either RuleError (NonEmpty Located)
    go at text = case T.uncons text of
      Nothing -> Right (Located {token = End, at} :| [])
      Just (first, rest)
        | first == ' ' -> go (at + 1) rest
        | isAsciiLower first -> let word = T.takeWhile isAsciiLower text in found (Word word) (T.length word)
        | isDigit first ->
            let digits = T.takeWhile isDigit text
                value = readDigits digits
             in if value > maxNumber then failed NumberTooLarge else found (Number value) (T.length digits)
        | first == '"' ->
            let content = T.takeWhile (/= '"') rest
                size = T.length content
             in if size == T.length rest then failed UnterminatedString else found (Quoted content) (size + 2)
        | T.elem first "<>=!" ->
            let size = if "=" `T.isPrefixOf` rest then 2 else 1
                symbol = T.take size text
             in if isJust (parseComparison symbol) then found (Symbol symbol) size else failed UnexpectedCharacter
        | T.elem first "(),+-*" -> found (Symbol (T.take 1 text)) 1
        | otherwise -> failed UnexpectedCharacter
      where
        found token size = NonEmpty.cons Located {token, at} <$> go (at + size) (T.drop size text)
        failed kind = Left RuleError {kind, at}

-- | Stays above 'maxNumber' once it is there, however many digits follow.
readDigits :: Text -> Int
readDigits = T.foldl' (\value digit -> min (maxNumber + 1) (value * 10 + digitToInt digit)) 0

-- Parser

-- | The tokens that are left; the last one is 'End'.
type Parser = StateT (NonEmpty Located) (Either RuleError)

parse :: Text -> Either RuleError Rule
parse text = tokenise text >>= evalStateT (anyOf <* end)
  where
    end =
      peek >>= \case
        End -> pure ()
        _ -> failWith UnexpectedToken

anyOf, allOf, unary, test :: Parser Rule
anyOf = joined Any <$> allOf `separatedBy` "or"
allOf = joined All <$> unary `separatedBy` "and"
unary = do
  isNegated <- accept "not"
  if isNegated then Not <$> unary else test
test =
  peek >>= \case
    Symbol "(" -> advance *> anyOf <* expect ")"
    Word "true" -> Always True <$ advance
    Word "false" -> Always False <$ advance
    Word "between" -> do
      advance *> expect "("
      value <- sum'
      low <- expect "," *> number
      high <- expect "," *> number
      Between value low high <$ expect ")"
    Word "blocks" -> do
      advance *> expect "("
      start <- gets NonEmpty.head
      category <- number
      when (category < 0 || category >= categoryCount) $ failAt start UnknownCategory
      Blocks category <$ expect ")"
    Word "tag" -> advance *> expect "has" *> (HasTag <$> string)
    Word word | Just field <- parseTextField word -> advance *> textTest field
    _ -> do
      left <- sum'
      comparison <- comparisonOperator
      Compare comparison left <$> sum'

joined :: ([Rule] -> Rule) -> [Rule] -> Rule
joined _ [part] = part
joined join parts = join parts

textTest :: TextField -> Parser Rule
textTest field =
  peek >>= \case
    Symbol "==" -> advance *> (Is field <$> string)
    Symbol "!=" -> advance *> (Not . Is field <$> string)
    Symbol symbol | isJust (parseComparison symbol) -> failWith TypeMismatch
    _ -> do
      isNegated <- accept "not"
      expect "in" *> expect "("
      values <- string `separatedBy` "," <* expect ")"
      pure (if isNegated then Not (OneOf field values) else OneOf field values)

sum', product', factor :: Parser Sum
sum' = product' >>= more
  where
    more left =
      peek >>= \case
        Symbol "+" -> advance *> product' >>= more . Arithmetic Plus left
        Symbol "-" -> advance *> product' >>= more . Arithmetic Minus left
        _ -> pure left
product' = factor >>= more
  where
    more left =
      peek >>= \case
        Symbol "*" -> advance *> factor >>= more . Arithmetic Times left
        _ -> pure left
factor =
  peek >>= \case
    Word word
      | isJust (parseTextField word) -> failWith TypeMismatch
      | Just field <- parseNumberField word -> Field field <$ advance
      | otherwise -> failWith UnknownField
    _ -> Constant <$> number

comparisonOperator :: Parser Comparison
comparisonOperator =
  peek >>= \case
    Symbol symbol | Just comparison <- parseComparison symbol -> comparison <$ advance
    _ -> failWith UnexpectedToken

number :: Parser Int
number = do
  isNegative <- accept "-"
  peek >>= \case
    Number value -> (if isNegative then -value else value) <$ advance
    Quoted _ -> failWith TypeMismatch
    _ -> failWith UnexpectedToken

string :: Parser Text
string =
  peek >>= \case
    Quoted text -> text <$ advance
    Number _ -> failWith TypeMismatch
    _ -> failWith UnexpectedToken

separatedBy :: Parser a -> Text -> Parser [a]
separatedBy part separator = do
  first <- part
  hasMore <- accept separator
  if hasMore then (first :) <$> separatedBy part separator else pure [first]

peek :: Parser Token
peek = gets (\(next :| _) -> next.token)

advance :: Parser ()
advance = modify' $ \case
  _ :| next : rest -> next :| rest
  end -> end

-- | Moves past the word or symbol if it is next.
accept :: Text -> Parser Bool
accept text = do
  token <- peek
  let isNext = case token of
        Word word -> word == text
        Symbol symbol -> symbol == text
        _ -> False
  isNext <$ when isNext advance

expect :: Text -> Parser ()
expect text = do
  isNext <- accept text
  when (not isNext) $ failWith UnexpectedToken

-- | Fails at the next token.
failWith :: ErrorKind -> Parser a
failWith kind = gets NonEmpty.head >>= \next -> failAt next kind

failAt :: Located -> ErrorKind -> Parser a
failAt located kind = lift (Left RuleError {kind, at = located.at})

-- Simplification

simplifySum :: Sum -> Sum
simplifySum = \case
  Arithmetic operator left right -> case (simplifySum left, simplifySum right) of
    (Constant a, Constant b) -> Constant (apply operator a b)
    (simpleLeft, simpleRight) -> Arithmetic operator simpleLeft simpleRight
  simple -> simple

simplify :: Rule -> Rule
simplify = \case
  All parts -> simplifyParts True parts
  Any parts -> simplifyParts False parts
  Not part -> case simplify part of
    Always value -> Always (not value)
    Not inner -> inner
    Compare comparison left right -> Compare (negated comparison) left right
    simple -> Not simple
  Compare comparison left right -> case (simplifySum left, simplifySum right) of
    (Constant a, Constant b) -> Always (holds comparison a b)
    (Constant a, simpleRight) -> Compare (mirrored comparison) simpleRight (Constant a)
    (simpleLeft, simpleRight) -> Compare comparison simpleLeft simpleRight
  Between value low high
    | low > high -> Always False
    | otherwise -> case simplifySum value of
        Constant a -> Always (low <= a && a <= high)
        simple -> Between simple low high
  OneOf field values -> case Set.toAscList (Set.fromList values) of
    [value] -> Is field value
    distinct -> OneOf field distinct
  simple -> simple

-- | For an 'All' if @neutral@ is true, else for an 'Any'.
simplifyParts :: Bool -> [Rule] -> Rule
simplifyParts neutral parts = case collect parts of
  Nothing -> Always (not neutral)
  Just [] -> Always neutral
  Just [part] -> part
  Just kept -> if neutral then All kept else Any kept
  where
    -- Nothing if a part decides the whole.
    collect :: [Rule] -> Maybe [Rule]
    collect [] = Just []
    collect (part : rest) = case simplify part of
      All nested | neutral -> (nested ++) <$> collect rest
      Any nested | not neutral -> (nested ++) <$> collect rest
      Always value
        | value == neutral -> collect rest
        | otherwise -> Nothing
      simple -> (simple :) <$> collect rest

-- Evaluation

evaluate :: Sum -> Screen -> Int
evaluate total screen = case total of
  Constant value -> value
  Field field -> readNumber field screen
  Arithmetic operator left right -> apply operator (evaluate left screen) (evaluate right screen)

matches :: Rule -> Screen -> Bool
matches rule screen = case rule of
  Always value -> value
  All parts -> all (`matches` screen) parts
  Any parts -> any (`matches` screen) parts
  Not part -> not (matches part screen)
  Compare comparison left right -> holds comparison (evaluate left screen) (evaluate right screen)
  Between total low high -> let value = evaluate total screen in low <= value && value <= high
  Is field value -> readText field screen == value
  OneOf field values -> readText field screen `elem` values
  HasTag tag -> tag `elem` screen.tags
  Blocks category -> testBit screen.blockedCategories category

-- Text

formatSum :: Sum -> Builder
formatSum = \case
  Constant value -> decimal value
  Field field -> numberFieldName field
  Arithmetic operator left right -> formatSum left <> symbol operator <> formatSum right
  where
    symbol = \case
      Plus -> " + "
      Minus -> " - "
      Times -> " * "

format :: Rule -> Builder
format = \case
  Always value -> if value then "true" else "false"
  All parts -> between " and " (map formatPart parts)
  Any parts -> between " or " (map format parts)
  Not part@(All _) -> "not (" <> format part <> ")"
  Not part -> "not " <> formatPart part
  Compare comparison left right -> formatSum left <> " " <> comparisonSymbol comparison <> " " <> formatSum right
  Between value low high -> "between(" <> formatSum value <> ", " <> decimal low <> ", " <> decimal high <> ")"
  Is field value -> textFieldName field <> " == " <> quoted value
  OneOf field values -> textFieldName field <> " in (" <> between ", " (map quoted values) <> ")"
  HasTag tag -> "tag has " <> quoted tag
  Blocks category -> "blocks(" <> decimal category <> ")"
  where
    between separator = mconcat . intersperse separator
    quoted text = "\"" <> Builder.fromText text <> "\""
    formatPart part@(Any _) = "(" <> format part <> ")"
    formatPart part = format part

-- Drawing

pick :: Vector a -> State Rng a
pick from = (from !) <$> below (V.length from)

drawList :: Vector Text -> State Rng Text
drawList from = do
  count <- (1 +) <$> below 5
  T.intercalate ", " <$> replicateM count (quote <$> pick from)

quote :: Text -> Text
quote text = "\"" <> text <> "\""

drawTest :: State Rng Text
drawTest = do
  op <- pick (V.fromList ["<", "<=", ">", ">=", "==", "!="])
  let small n = T.show <$> below n
  below 12 >>= \case
    0 -> (\list -> "country in (" <> list <> ")") <$> drawList countries
    1 -> (\list -> "country not in (" <> list <> ")") <$> drawList countries
    2 -> (\list -> "venue in (" <> list <> ")") <$> drawList venues
    3 -> do
      equality <- (\n -> if n == 0 then "==" else "!=") <$> below 2
      venue <- pick venues
      pure (T.unwords ["venue", equality, quote venue])
    4 -> ("tag has " <>) . quote <$> pick allTags
    5 -> (\n -> T.unwords ["floor", op, T.show (50 + n)]) <$> below 1950
    6 -> (\n -> T.unwords [n, op, "impressions"]) <$> small 200_000
    7 -> do
      low <- below 9
      high <- (low - 1 +) <$> below 6
      pure (T.concat ["between(open, ", T.show low, ", ", T.show high, ")"])
    8 -> (\category -> "blocks(" <> category <> ")") <$> small 24
    9 -> (\n -> T.unwords ["width * height", op, T.show (1 + n), "* 1000000"]) <$> below 8
    10 -> do
      hours <- (10 +) <$> below 8
      more <- small 5
      pure (T.unwords ["close - open", op, T.show hours, "+", more])
    _ -> do
      isTrue <- (== 0) <$> below 2
      if isTrue
        then pure "true"
        else do
          a <- small 9
          b <- small 9
          c <- small 9
          pure (T.unwords [a, "* 2", op, b, "-", c])

-- | Parts go without brackets half of the time, which leaves their grouping to precedence.
drawRule :: Int -> State Rng Text
drawRule 0 = drawTest
drawRule depth = do
  isTest <- (== 0) <$> below 5
  if isTest then drawTest else drawParts
  where
    drawParts = do
      kind <- below 5
      if kind == 0
        then ("not " <>) <$> drawPart
        else do
          count <- (2 +) <$> below 3
          T.intercalate (if kind <= 2 then " and " else " or ") <$> replicateM count drawPart
    drawPart = do
      part <- drawRule (depth - 1)
      hasBrackets <- (== 0) <$> below 2
      pure (if hasBrackets then "(" <> part <> ")" else part)

invalidTests :: Vector Text
invalidTests =
  V.fromList ["floor == \"GB\"", "country < 5", "venue == 5", "country * 2 > 5", "blocks(24)", "floor < 1000000001"]

damage :: Text -> State Rng Text
damage text = do
  kind <- below 3
  (before, after) <- (`T.splitAt` text) <$> below (T.length text)
  case kind of
    0 -> pure before
    1 -> (\stray -> before <> T.singleton stray <> after) <$> pick (V.fromList "\"(),<$&x9")
    _ -> (\invalid -> text <> " and " <> invalid) <$> pick invalidTests

drawText :: State Rng Text
drawText = do
  text <- drawRule 3
  isDamaged <- (== 0) <$> below 8
  if isDamaged then damage text else pure text

hashRule :: Vector Screen -> Hash -> Text -> Hash
hashRule pool hash text = case simplify <$> parse text of
  Left RuleError {kind, at} -> hash `addInt` fromEnum kind `addInt` at
  Right rule -> hash `addString` Lazy.toStrict (Builder.toLazyText (format rule)) `addInt` count `addInt` idSum
    where
      (count, idSum) = V.foldl' include (0, 0) pool
      include (!n, !total) screen
        | matches rule screen = (n + 1, total + screen.id)
        | otherwise = (n, total)

main :: IO ()
main = do
  pool <- prepared (makePool 6_000 6)
  run $ \i -> do
    screens <- opaque pool
    let next hash _ = do
          text <- drawText
          pure $! hashRule screens hash text
    pure (hashValue (evalState (foldM next newHash [1 .. rules]) (newRng (fromIntegral i))))
