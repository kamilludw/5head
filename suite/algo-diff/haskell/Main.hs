module Main (main) where

import Control.Monad (foldM, replicateM)
import Control.Monad.ST (runST)
import Control.Monad.State.Strict (State, evalState)
import Data.ByteString (ByteString)
import Data.ByteString qualified as B
import Data.ByteString.Builder (Builder)
import Data.ByteString.Builder qualified as Builder
import Data.HashMap.Strict (HashMap)
import Data.HashMap.Strict qualified as HashMap
import Data.List (mapAccumL)
import Data.List.NonEmpty (NonEmpty (..))
import Data.List.NonEmpty qualified as NonEmpty
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding (encodeUtf8Builder)
import Data.Vector (Vector)
import Data.Vector qualified as V
import Data.Vector.Unboxed ((!))
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable qualified as M
import Data.Word (Word32)
import Lib

documents :: Word32
documents = 8

lineCount, context :: Int
lineCount = 3_000
context = 3

wordList :: Vector Text
wordList =
  V.fromList
    [ "screen", "loop", "slot", "region", "street", "floor", "price", "window", "hour", "day", "list", "map",
      "when", "then", "else", "return", "set", "get", "from", "to", "count", "limit", "first", "last"
    ]

joinLines :: [Text] -> Text
joinLines = T.intercalate "\n"

splitLines :: Text -> [Text]
splitLines = T.split (== '\n')

drawLine :: State Rng Text
drawLine = do
  indent <- (`T.replicate` "  ") <$> below 4
  kind <- below 10
  case kind of
    0 -> pure ""
    1 -> pure (indent <> "}")
    _ -> do
      count <- (2 +) <$> below 6
      (indent <>) . T.unwords <$> replicateM count ((wordList V.!) <$> below (V.length wordList))

makeDocument :: Word32 -> Text
makeDocument seed = joinLines (evalState (replicateM lineCount drawLine) (newRng seed))

revise :: Text -> State Rng Text
revise text = joinLines <$> go (splitLines text)
  where
    go [] = pure []
    go (line : rest) = below 100 >>= follow line rest

    follow :: Text -> [Text] -> Int -> State Rng [Text]
    follow line rest fate
      | fate < 3 = go rest
      | fate < 6 = write 1 (go rest)
      | fate < 9 = write 1 ((line :) <$> go rest)
      | fate == 9 = below 20 >>= \more -> go (drop more rest)
      | fate == 10 = below 20 >>= \more -> write (1 + more) ((line :) <$> go rest)
      | otherwise = (line :) <$> go rest

    write count others = (++) <$> replicateM count drawLine <*> others

-- | The number of each line seen so far, and the next one to give away.
data Numbers = Numbers {known :: HashMap Text Int, next :: Int}

-- | Equal lines get equal numbers.
numberLines :: Numbers -> [Text] -> (Numbers, [Int])
numberLines = mapAccumL $ \numbers line -> case HashMap.lookup line numbers.known of
  Just number -> (numbers, number)
  Nothing -> (Numbers {known = HashMap.insert line numbers.next numbers.known, next = numbers.next + 1}, numbers.next)

-- | How far each diagonal @k = x - y@ from @-edits@ to @edits@ got in the old version.
data Reach = Reach {edits :: Int, furthest :: U.Vector Int}

-- | Whether the best way to diagonal @k@ in round @d@ adds a line, coming from @k + 1@. Takes how far the diagonals
-- below and above got.
comesByAdding :: Int -> Int -> Int -> Int -> Bool
comesByAdding k d lower upper = k == -d || (k /= d && lower < upper)

-- | Myers' greedy algorithm: for each round but the last, how far the diagonals got. The latest round comes first.
findRounds :: U.Vector Int -> U.Vector Int -> [Reach]
findRounds old new = runST $ do
  -- Diagonal 0 is in the middle.
  let centre = U.length old + U.length new + 1
  furthest <- M.replicate (2 * centre + 1) 0
  let go d rounds = do
        isLast <- extend d (-d)
        if isLast
          then pure rounds
          else do
            window <- U.freeze (M.slice (centre - d) (2 * d + 1) furthest)
            go (d + 1) (Reach {edits = d, furthest = window} : rounds)
      extend d k
        | k > d = pure False
        | otherwise = do
            lower <- M.read furthest (centre + k - 1)
            upper <- M.read furthest (centre + k + 1)
            let start = if comesByAdding k d lower upper then upper else lower + 1
                x = followEqual start (start - k)
            M.write furthest (centre + k) x
            if x >= U.length old && x - k >= U.length new then pure True else extend d (k + 2)
  go 0 []
  where
    followEqual :: Int -> Int -> Int
    followEqual x y
      | x < U.length old && y < U.length new && old ! x == new ! y = followEqual (x + 1) (y + 1)
      | otherwise = x

-- | The old lines from @oldStart@ to @oldEnd@ give way to the new ones from @newStart@ to @newEnd@.
data Change = Change {oldStart :: Int, oldEnd :: Int, newStart :: Int, newEnd :: Int}

-- | Follows the rounds back from the diagonal where both versions end.
findChanges :: Int -> [Reach] -> [Change]
findChanges = go []
  where
    go changes _ [] = changes
    go changes k (reach : earlier) = go changed from earlier
      where
        at diagonal = reach.furthest ! (reach.edits + diagonal)
        isAdded = comesByAdding k (reach.edits + 1) (at (k - 1)) (at (k + 1))
        !from = if isAdded then k + 1 else k - 1
        oldStart = at from
        newStart = oldStart - from
        edit
          | isAdded = Change {oldStart, oldEnd = oldStart, newStart, newEnd = newStart + 1}
          | otherwise = Change {oldStart, oldEnd = oldStart + 1, newStart, newEnd = newStart}
        !changed = join edit changes
    join edit (next : later)
      | next.oldStart == edit.oldEnd && next.newStart == edit.newEnd =
          Change {oldStart = edit.oldStart, oldEnd = next.oldEnd, newStart = edit.newStart, newEnd = next.newEnd} : later
    join edit changes = edit : changes

data Kind = Keep | Drop | Add
  deriving stock (Eq)

data HunkLine = HunkLine {kind :: Kind, text :: Text}

data Hunk = Hunk {oldFirst :: Int, oldCount :: Int, newFirst :: Int, newCount :: Int, body :: [HunkLine]}

makeHunks :: Vector Text -> Vector Text -> [Change] -> [Hunk]
makeHunks old new = map (makeHunk old new) . foldr share []
  where
    share change (near : others)
      | (NonEmpty.head near).oldStart - change.oldEnd <= 2 * context = NonEmpty.cons change near : others
    share change others = (change :| []) : others

makeHunk :: Vector Text -> Vector Text -> NonEmpty Change -> Hunk
makeHunk old new changes =
  Hunk
    { oldFirst,
      oldCount = length body - added,
      newFirst = first.newStart - before,
      newCount = length body - dropped,
      body
    }
  where
    first = NonEmpty.head changes
    before = min context first.oldStart
    oldFirst = first.oldStart - before
    dropped = sum (fmap (\change -> change.oldEnd - change.oldStart) changes)
    added = sum (fmap (\change -> change.newEnd - change.newStart) changes)
    body = follow oldFirst (NonEmpty.toList changes)
    follow at [] = range Keep old at (min (V.length old) (at + context))
    follow at (change : rest) =
      range Keep old at change.oldStart
        ++ range Drop old change.oldStart change.oldEnd
        ++ range Add new change.newStart change.newEnd
        ++ follow change.oldEnd rest
    range kind from start end = [HunkLine {kind, text} | text <- V.toList (V.slice start (end - start) from)]

formatPatch :: [Hunk] -> ByteString
formatPatch = B.toStrict . Builder.toLazyByteString . foldMap formatHunk
  where
    formatHunk :: Hunk -> Builder
    formatHunk hunk = heading hunk <> foldMap formatLine hunk.body
    heading hunk = "@@ -" <> range hunk.oldFirst hunk.oldCount <> " +" <> range hunk.newFirst hunk.newCount <> " @@\n"
    range start count = Builder.intDec (start + 1) <> "," <> Builder.intDec count
    formatLine line = prefix line.kind <> encodeUtf8Builder line.text <> "\n"
    prefix = \case
      Keep -> " "
      Drop -> "-"
      Add -> "+"

applyPatch :: Vector Text -> [Hunk] -> Either String [Text]
applyPatch old = go 0
  where
    go :: Int -> [Hunk] -> Either String [Text]
    go at [] = Right (V.toList (V.drop at old))
    go at (hunk : rest) = (V.toList (V.slice at (hunk.oldFirst - at) old) ++) <$> follow hunk.oldFirst hunk.body rest

    follow at [] rest = go at rest
    follow at (line : more) rest
      | line.kind == Add = (line.text :) <$> follow at more rest
      | old V.!? at /= Just line.text = Left ("the patch does not fit at line " <> show (at + 1))
      | line.kind == Drop = follow (at + 1) more rest
      | otherwise = (line.text :) <$> follow (at + 1) more rest

compareVersions :: Bool -> Hash -> Text -> Text -> Hash
compareVersions hashesText hash text revised
  | fmap joinLines (applyPatch old hunks) /= Right revised = error "the patch does not lead to the new version"
  | hashesText = addBytes measured patch
  | otherwise = measured
  where
    oldLines = splitLines text
    newLines = splitLines revised
    old = V.fromList oldLines
    new = V.fromList newLines
    (numbers, oldNumbers) = numberLines Numbers {known = HashMap.empty, next = 0} oldLines
    (_, newNumbers) = numberLines numbers newLines
    rounds = findRounds (U.fromList oldNumbers) (U.fromList newNumbers)
    hunks = makeHunks old new (findChanges (V.length old - V.length new) rounds)
    patch = formatPatch hunks
    measured = foldl' addHeading (addInt hash (length rounds)) hunks `addInt` B.length patch
    addHeading h hunk = foldl' addInt h [hunk.oldFirst, hunk.oldCount, hunk.newFirst, hunk.newCount]

main :: IO ()
main = do
  texts <- prepared (map makeDocument [1 .. documents])
  run $ \i -> do
    versions <- opaque texts
    let next hash text = do
          revised <- revise text
          pure $! compareVersions (i `rem` 8 == 7) hash text revised
    pure (hashValue (evalState (foldM next newHash versions) (newRng (fromIntegral i))))
