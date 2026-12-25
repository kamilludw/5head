module Main (main) where

import Control.DeepSeq (NFData)
import Control.Monad (foldM, replicateM)
import Control.Monad.State.Strict (State, evalState)
import Data.Char (chr, ord)
import Data.HashMap.Strict (HashMap)
import Data.HashMap.Strict qualified as HashMap
import Data.List (sortOn)
import Data.Maybe (fromMaybe)
import Data.Ord (Down (..))
import Data.Text (Text)
import Data.Text qualified as T
import Data.Vector.Strict (Vector, (!))
import Data.Vector.Strict qualified as V
import GHC.Generics (Generic)
import Lib

nameCount, namesToday, suggestions, lookups, limit :: Int
nameCount = 100_000
namesToday = 2_000
suggestions = 1_000
lookups = 4_000
limit = 10

data Name = Name {id :: Int, text :: Text, weight :: Int}
  deriving stock (Generic)

instance NFData Name

syllables :: Vector Text
syllables =
  V.fromList
    [ "an", "bel", "cor", "dra", "el", "fim", "gor", "hal", "in", "jas", "kel", "lor",
      "mi", "nor", "ost", "pra", "quil", "ros", "sta", "tor", "um", "vel", "wes", "zan"
    ]

drawName :: Int -> State Rng Name
drawName number = do
  count <- (3 +) <$> below 2
  word <- T.concat <$> replicateM count ((syllables !) <$> below (V.length syllables))
  hasNumber <- (/= 0) <$> below 4
  text <- if hasNumber then (\n -> word <> " " <> T.show (1 + n)) <$> below 99 else pure word
  u <- float
  pure Name {id = number, text, weight = truncate (u * u * u * 1_000_000)}

-- | The best name has the lowest.
rank :: Name -> (Down Int, Int)
rank name = (Down name.weight, name.id)

isBetter :: Name -> Name -> Bool
isBetter a b = a.weight > b.weight || a.weight == b.weight && a.id < b.id

betterOf :: Name -> Name -> Name
betterOf a b = if a `isBetter` b then a else b

data Node = Node
  { children :: HashMap Char Node,
    -- | The name that ends here.
    name :: Maybe Name,
    -- | The best name here or below.
    best :: Name
  }
  deriving stock (Generic)

instance NFData Node

leaf :: Name -> Node
leaf best = Node {children = HashMap.empty, name = Nothing, best}

-- | Of at least one name.
makeTrie :: Vector Name -> Node
makeTrie names = V.foldl' (\root name -> insert name name.text root) (leaf (V.head names)) names

-- | Puts the name where the letters lead.
insert :: Name -> Text -> Node -> Node
insert name letters node = case T.uncons letters of
  Nothing -> Node {children = node.children, name = Just $! maybe name (betterOf name) node.name, best}
  Just (letter, rest) -> Node {children = HashMap.alter insertRest letter node.children, name = node.name, best}
    where
      insertRest = Just . insert name rest . fromMaybe (leaf name)
  where
    best = betterOf name node.best

walk :: Text -> Node -> Maybe Node
walk letters node = case T.uncons letters of
  Nothing -> Just node
  Just (letter, rest) -> HashMap.lookup letter node.children >>= walk rest

-- | A name, or a node that stands for all names below it.
data Candidate = Exactly Name | Below Node

bestOf :: Candidate -> Name
bestOf = \case
  Exactly name -> name
  Below node -> node.best

-- | A pairing heap with the best candidate on top.
data Heap = Empty | Heap Candidate [Heap]

merge :: Heap -> Heap -> Heap
merge Empty heap = heap
merge heap Empty = heap
merge one@(Heap a below1) other@(Heap b below2)
  | bestOf a `isBetter` bestOf b = Heap a (other : below1)
  | otherwise = Heap b (one : below2)

push :: Heap -> Candidate -> Heap
push heap candidate = merge heap (Heap candidate [])

mergeAll :: [Heap] -> Heap
mergeAll = \case
  one : other : rest -> merge (merge one other) (mergeAll rest)
  [heap] -> heap
  [] -> Empty

-- | The best names that start with the prefix.
suggest :: Text -> Node -> [Name]
suggest prefix root = maybe [] (\start -> take limit (bestFirst (push Empty (Below start)))) (walk prefix root)
  where
    bestFirst = \case
      Empty -> []
      Heap (Exactly name) rest -> name : bestFirst (mergeAll rest)
      Heap (Below node) rest -> bestFirst (HashMap.foldl' (\heap child -> push heap (Below child)) named node.children)
        where
          named = foldl' (\heap name -> push heap (Exactly name)) (mergeAll rest) node.name

-- | The names within one edit of the query, in no particular order.
lookup' :: Text -> Node -> [Name]
lookup' = go []
  where
    go found query node = case T.uncons query of
      Nothing -> HashMap.foldl' addName (addName found node) node.children
      Just (letter, rest) -> maybe edited (go edited rest) (HashMap.lookup letter node.children)
        where
          edited = HashMap.foldlWithKey' edit (add' found (walk rest node)) node.children
          edit names other child
            | other == letter = extra
            | otherwise = add' extra (walk rest child)
            where
              extra = add' names (walk query child)
    add' found = maybe found (addName found)
    addName found node = case node.name of
      Just name | all (\known -> known.id /= name.id) found -> name : found
      _ -> found

misspell :: Text -> State Rng Text
misspell text = do
  at <- below (T.length text)
  kind <- below 3
  let (before, after) = T.splitAt at text
  if kind == 0
    then pure (before <> T.drop 1 after)
    else do
      letter <- (\n -> chr (ord 'a' + n)) <$> below 26
      pure (T.concat [before, T.singleton letter, if kind == 2 then after else T.drop 1 after])

hashNames :: Hash -> [Name] -> Hash
hashNames hash names = foldl' (\h name -> addInt h name.id) (addInt hash (length names)) names

iteration :: Vector Name -> Node -> State Rng Hash
iteration names index = do
  today <- V.generateM namesToday (\n -> drawName (nameCount + n))
  let indexToday = makeTrie today
      drawText = do
        isNew <- (== 0) <$> below 8
        if isNew then (\n -> (today ! n).text) <$> below namesToday else (\n -> (names ! n).text) <$> below nameCount
      inBoth search = sortOn rank (search index ++ search indexToday)
      nextSuggestion hash _ = do
        prefix <- flip T.take <$> drawText <*> ((1 +) <$> below 6)
        pure $! hashNames hash (take limit (inBoth (suggest prefix)))
      nextLookup hash _ = do
        misspelt <- drawText >>= misspell
        isWorse <- (== 0) <$> below 4
        query <- if isWorse then misspell misspelt else pure misspelt
        pure $! hashNames hash (inBoth (lookup' query))
  suggested <- foldM nextSuggestion newHash [1 .. suggestions]
  foldM nextLookup suggested [1 .. lookups]

main :: IO ()
main = do
  names <- prepared (evalState (V.generateM nameCount drawName) (newRng 1))
  index <- prepared (makeTrie names)
  run $ \i -> do
    known <- opaque names
    trie <- opaque index
    pure (hashValue (evalState (iteration known trie) (newRng (fromIntegral (i + 2)))))
