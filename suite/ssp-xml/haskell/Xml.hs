{-# LANGUAGE MultiWayIf #-}

module Xml
  ( -- * Reading
    Fault (..),
    XmlError (..),
    Tag (..),
    XmlReader,
    runReader,
    failWith,
    foldChildren,
    readText,
    skip,
    attribute,

    -- * Writing
    Style (..),
    Attribute,
    Markup,
    document,
    nested,
    element,
    urlElement,
    raw,
  )
where

import Control.Monad ((<$!>), (>=>))
import Control.Monad.State.Strict (StateT, evalStateT, get, gets, modify')
import Control.Monad.Trans.Class (lift)
import Data.Char (chr, isAscii, isAsciiLower, isAsciiUpper, isDigit, ord)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Lazy qualified as Lazy
import Data.Text.Lazy.Builder (Builder, fromText, toLazyText)
import Data.Text.Read (Reader, decimal, hexadecimal)
import Numeric (showHex)

data Fault = Unterminated | Mismatch | Entity | Syntax | Value
  deriving stock (Enum)

-- | What is wrong, and the text that was left there.
data XmlError = XmlError {fault :: Fault, rest :: Text}

-- Reading

data Tag = Tag {name :: Text, attributes :: [(Text, Text)]}

data Token = Start Tag | End | Characters Text | EndOfText

data Position = Position
  { rest :: Text,
    -- | The names of the open elements, the innermost first.
    open :: [Text],
    -- | The last tag closed itself: its end is still to come.
    selfClosed :: Bool
  }

-- | A pull parser.
type XmlReader = StateT Position (Either XmlError)

runReader :: XmlReader a -> Text -> Either XmlError a
runReader reader text = evalStateT reader Position {rest = text, open = [], selfClosed = False}

failWith :: Fault -> XmlReader a
failWith fault = do
  rest <- gets (.rest)
  lift (Left XmlError {fault, rest})

-- | Combines what was found so far with each child of the open element, which the step must read to its end.
foldChildren :: (a -> Tag -> XmlReader a) -> a -> XmlReader a
foldChildren step found = nextChild >>= maybe (pure found) (step found >=> foldChildren step)

-- | The next child of the open element, or nothing at the end of the open one.
nextChild :: XmlReader (Maybe Tag)
nextChild =
  next >>= \case
    Start tag -> pure (Just tag)
    Characters _ -> nextChild
    End -> pure Nothing
    EndOfText -> pure Nothing

-- | The text of the open element, up to its end.
readText :: XmlReader Text
readText = T.strip . T.concat <$!> parts
  where
    parts =
      next >>= \case
        Start _ -> skip >> parts
        Characters text -> (text :) <$> parts
        End -> pure []
        EndOfText -> pure []

-- | Passes over the rest of the open element.
skip :: XmlReader ()
skip = foldChildren (\() _ -> skip) ()

attribute :: Text -> Tag -> XmlReader Text
attribute name tag = maybe (failWith Value) pure (lookup name tag.attributes)

next :: XmlReader Token
next = do
  Position {rest, open, selfClosed} <- get
  if
    | selfClosed -> End <$ modify' (\position -> position {open = drop 1 open, selfClosed = False})
    | T.null rest -> if null open then pure EndOfText else failWith Unterminated
    | Just inner <- T.stripPrefix "<!--" rest -> through "-->" inner >> next
    | Just inner <- T.stripPrefix "<?" rest -> through "?>" inner >> next
    | Just inner <- T.stripPrefix "<![CDATA[" rest -> Characters <$> through "]]>" inner
    | Just inner <- T.stripPrefix "</" rest -> through ">" inner >>= close open . T.stripEnd
    | Just inner <- T.stripPrefix "<" rest -> goTo inner >> Start <$> readTag
    | (text, markup) <- T.break (== '<') rest -> goTo markup >> Characters <$> unescape text
  where
    close (name : others) closed | name == closed = End <$ modify' (\position -> position {open = others})
    close _ _ = failWith Mismatch

goTo :: Text -> XmlReader ()
goTo rest = modify' (\Position {open, selfClosed} -> Position {rest, open, selfClosed})

-- | Goes past the closing mark in the text, and returns what is before it.
through :: Text -> Text -> XmlReader Text
through closing text
  | T.null found = failWith Unterminated
  | otherwise = inner <$ goTo (T.drop (T.length closing) found)
  where
    (inner, found) = T.breakOn closing text

readTag :: XmlReader Tag
readTag = do
  name <- readName
  attributes <- readAttributes
  modify' (\position -> position {open = name : position.open})
  pure Tag {name, attributes}

readAttributes :: XmlReader [(Text, Text)]
readAttributes = do
  rest <- gets (T.dropWhile isXmlSpace . (.rest))
  if
    | Just inner <- T.stripPrefix ">" rest -> [] <$ goTo inner
    | Just inner <- T.stripPrefix "/>" rest -> do
        goTo inner
        [] <$ modify' (\position -> position {selfClosed = True})
    | otherwise -> do
        goTo rest
        name <- readName
        value <- gets (.rest) >>= readValue
        ((name, value) :) <$> readAttributes
  where
    isXmlSpace char = char `elem` [' ', '\n', '\t', '\r']
    readValue rest
      | Just inner <- T.stripPrefix "=\"" rest = through "\"" inner >>= unescape
      | Just inner <- T.stripPrefix "='" rest = through "'" inner >>= unescape
      | otherwise = failWith Syntax

readName :: XmlReader Text
readName = do
  (name, others) <- gets (T.span isNameChar . (.rest))
  if T.null name then failWith Syntax else name <$ goTo others
  where
    isNameChar char = isAsciiLower char || isAsciiUpper char || isDigit char || char `elem` ['-', '.', ':', '_']

unescape :: Text -> XmlReader Text
unescape text = T.concat <$!> parts text
  where
    parts some
      | T.null special = pure [plain]
      | Just char <- characterOf entity,
        not (T.null others) =
          ([plain, T.singleton char] ++) <$> parts (T.drop 1 others)
      | otherwise = failWith Entity
      where
        (plain, special) = T.break (== '&') some
        (entity, others) = T.break (== ';') (T.drop 1 special)

-- | What stands between @&@ and @;@.
characterOf :: Text -> Maybe Char
characterOf entity = case entity of
  "amp" -> Just '&'
  "lt" -> Just '<'
  "gt" -> Just '>'
  "quot" -> Just '"'
  "apos" -> Just '\''
  _
    | Just digits <- T.stripPrefix "#x" entity -> character hexadecimal digits
    | Just digits <- T.stripPrefix "#" entity -> character decimal digits
    | otherwise -> Nothing
  where
    character :: Reader Integer -> Text -> Maybe Char
    character number digits = case number digits of
      Right (code, "") | isCharacter code -> Just (chr (fromInteger code))
      _ -> Nothing
    isCharacter code = 0 < code && code <= 0x10ffff && not (0xd800 <= code && code <= 0xdfff)

-- Writing

data Style = Style
  { -- | Write URLs as CDATA.
    cdata :: Bool,
    -- | Write characters beyond ASCII as references.
    references :: Bool
  }

type Attribute = (Text, Text)

-- | Whole lines, at a depth.
type Markup = Style -> Int -> Builder

document :: Style -> Markup -> Text
document style root =
  Lazy.toStrict (toLazyText ("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n" <> root style 0))

nested :: Text -> [Attribute] -> [Markup] -> Markup
nested name attributes children style depth =
  startTag name attributes style depth
    <> "\n"
    <> foldMap (\child -> child style (depth + 1)) children
    <> indent depth
    <> endTag name

element :: Text -> [Attribute] -> Text -> Markup
element name attributes text style depth = startTag name attributes style depth <> escaped style text <> endTag name

urlElement :: Text -> [Attribute] -> Text -> Markup
urlElement name attributes url style depth
  | style.cdata = startTag name attributes style depth <> "<![CDATA[" <> fromText url <> "]]>" <> endTag name
  | otherwise = element name attributes url style depth

-- | A line of markup as it stands.
raw :: Text -> Markup
raw markup _ depth = indent depth <> fromText markup <> "\n"

indent :: Int -> Builder
indent depth = foldMap (const "  ") [1 .. depth]

startTag :: Text -> [Attribute] -> Markup
startTag name attributes style depth = indent depth <> "<" <> fromText name <> foldMap write attributes <> ">"
  where
    write (key, value) = " " <> fromText key <> "=\"" <> escaped style value <> "\""

endTag :: Text -> Builder
endTag name = "</" <> fromText name <> ">\n"

-- | Copies the runs between the characters it replaces.
escaped :: Style -> Text -> Builder
escaped style text = case T.uncons special of
  Nothing -> fromText plain
  Just (char, others) -> fromText plain <> replacement char <> escaped style others
  where
    (plain, special) = T.break isSpecial text
    isSpecial char = char `elem` ['&', '<', '>', '"', '\''] || style.references && not (isAscii char)

replacement :: Char -> Builder
replacement char = case char of
  '&' -> "&amp;"
  '<' -> "&lt;"
  '>' -> "&gt;"
  '"' -> "&quot;"
  '\'' -> "&apos;"
  _
    | code < 256 -> "&#" <> fromText (T.show code) <> ";"
    | otherwise -> "&#x" <> fromText (T.toUpper (T.pack (showHex code ""))) <> ";"
  where
    code = ord char
