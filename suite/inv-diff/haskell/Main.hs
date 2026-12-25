module Main (main) where

import Control.Monad (forM_)
import Control.Monad.State.Strict (State, evalState, evalStateT, lift)
import Data.Bits (complementBit)
import Data.HashMap.Strict (HashMap)
import Data.HashMap.Strict qualified as HashMap
import Data.HashSet qualified as HashSet
import Data.Text (Text)
import Data.Vector (Vector, (!))
import Data.Vector qualified as V
import Data.Vector.Mutable qualified as M
import Data.Word (Word32)
import Lib
import Lib.Pool

data Field
  = Name
  | Country
  | City
  | Lat
  | Lon
  | Venue
  | Width
  | Height
  | FloorCents
  | WeeklyImpressions
  | OpenHour
  | CloseHour
  | BlockedCategories
  | Tags
  deriving stock (Bounded, Enum, Show)

data Value = Text Text | Int Int | Float Double | Texts [Text]
  deriving stock (Eq, Show)

data Change = Change {field :: Field, from :: Value, to :: Value}

data ScreenChange = ScreenChange {code :: Text, changes :: [Change]}

data Patch = Patch {removed :: Vector Text, added :: Vector Screen, changed :: Vector ScreenChange}

valueOf :: Screen -> Field -> Value
valueOf s = \case
  Name -> Text s.name
  Country -> Text s.country
  City -> Text s.city
  Lat -> Float s.lat
  Lon -> Float s.lon
  Venue -> Text s.venue
  Width -> Int s.width
  Height -> Int s.height
  FloorCents -> Int s.floorCents
  WeeklyImpressions -> Int s.weeklyImpressions
  OpenHour -> Int s.openHour
  CloseHour -> Int s.closeHour
  BlockedCategories -> Int s.blockedCategories
  Tags -> Texts s.tags

applyChange :: Screen -> Change -> Screen
applyChange s Change {field, to} = case (field, to) of
  (Name, Text name) -> s {name}
  (Country, Text country) -> s {country}
  (City, Text city) -> s {city}
  (Lat, Float lat) -> s {lat}
  (Lon, Float lon) -> s {lon}
  (Venue, Text venue) -> s {venue}
  (Width, Int width) -> s {width}
  (Height, Int height) -> s {height}
  (FloorCents, Int floorCents) -> s {floorCents}
  (WeeklyImpressions, Int weeklyImpressions) -> s {weeklyImpressions}
  (OpenHour, Int openHour) -> s {openHour}
  (CloseHour, Int closeHour) -> s {closeHour}
  (BlockedCategories, Int blockedCategories) -> s {blockedCategories}
  (Tags, Texts tags) -> s {tags}
  _ -> error (show field ++ " cannot be " ++ show to)

diffScreen :: Screen -> Screen -> [Change]
diffScreen before after =
  [ Change {field, from, to}
  | field <- [minBound .. maxBound],
    let from = valueOf before field
        to = valueOf after field,
    from /= to
  ]

indexByCode :: Vector Screen -> HashMap Text Screen
indexByCode = V.foldl' (\index s -> HashMap.insert s.code s index) HashMap.empty

diff :: Vector Screen -> Vector Screen -> Patch
diff older newer = Patch {removed, added, changed = V.filter (not . null . (.changes)) common}
  where
    before = indexByCode older
    after = indexByCode newer
    removed = V.filter (not . (`HashMap.member` after)) (V.map (.code) older)
    (added, common) = V.partitionWith compareToOld newer
    compareToOld s = case HashMap.lookup s.code before of
      Nothing -> Left s
      Just old -> Right $! ScreenChange {code = s.code, changes = diffScreen old s}

apply :: Vector Screen -> Patch -> Vector Screen
apply older patch = V.mapMaybe update older <> patch.added
  where
    removed = HashSet.fromList (V.toList patch.removed)
    changesOf = HashMap.fromList [(change.code, change.changes) | change <- V.toList patch.changed]
    update s
      | HashSet.member s.code removed = Nothing
      | otherwise = Just $! maybe s (foldl' applyChange s) (HashMap.lookup s.code changesOf)

isEmpty :: Patch -> Bool
isEmpty patch = V.null patch.removed && V.null patch.added && V.null patch.changed

-- --- Snapshots

nights, firstNight, joining :: Int
nights = 8
firstNight = 20_000
joining = 400

times :: Int -> (a -> State Rng a) -> a -> State Rng a
times n act value
  | n == 0 = pure value
  | otherwise = act value >>= times (n - 1) act

edit :: Screen -> State Rng Screen
edit s =
  below 9 >>= \case
    0 -> (\n -> s {floorCents = 50 + n}) <$> below 1950
    1 -> (\n -> s {weeklyImpressions = 500 + n}) <$> below 400_000
    2 -> (\n -> s {name = s.name <> suffixes ! n}) <$> below 4
    3 -> do
      north <- float
      east <- float
      pure s {lat = s.lat + (north - 0.5) * 0.001, lon = s.lon + (east - 0.5) * 0.001}
    4 -> (\n -> s {venue = venues ! n}) <$> below 16
    5 -> pure s {width = s.height, height = s.width}
    6 -> do
      openHour <- below 10
      closeHour <- (20 +) <$> below 5
      pure s {openHour, closeHour}
    7
      | length s.tags > 2 -> pure s {tags = drop 1 s.tags}
      | otherwise -> (\n -> s {tags = s.tags ++ [allTags ! n]}) <$> below 32
    _ -> (\n -> s {blockedCategories = complementBit s.blockedCategories n}) <$> below 24

suffixes :: Vector Text
suffixes = V.fromList [" A", " B", " C", " D"]

shuffle :: Word32 -> Vector a -> Vector a
shuffle seed = V.modify $ \items ->
  flip evalStateT (newRng seed) $ forM_ [M.length items - 1, M.length items - 2 .. 1] $ \n -> do
    other <- below (n + 1)
    lift (M.swap items n other)

makeSnapshot :: Int -> Vector Screen
makeSnapshot night = shuffle (fromIntegral (200 + night)) (foldl' nextNight (V.take firstNight pool) [1 .. night])
  where
    pool = makePool (firstNight + joining * (nights - 1)) 4
    nextNight screens n = evalState (changed screens) (newRng (fromIntegral (100 + n))) <> joined
      where
        joined = V.slice (firstNight + joining * (n - 1)) joining pool
    changed screens = V.filterM (const ((/= 0) <$> below 50)) screens >>= V.mapM maybeEdit
    maybeEdit screen = do
      isEdited <- (== 0) <$> below 20
      if isEdited then below 3 >>= \more -> times (1 + more) edit screen else pure screen

-- --- Hashing

isProven :: Vector Screen -> Vector Screen -> Patch -> Bool
isProven older newer patch = isEmpty (diff result newer) && V.length result == V.length newer
  where
    result = apply older patch

hashValueOf :: Hash -> Value -> Hash
hashValueOf hash = \case
  Text text -> addString hash text
  Int n -> addFloat hash (fromIntegral n)
  Float x -> addFloat hash x
  Texts texts -> foldl' addString (hash `addInt` length texts) texts

hashPatch :: Patch -> Hash
hashPatch patch = V.foldl' hashChanges (addedHash `addInt` V.length patch.changed) patch.changed
  where
    removedHash = hashCodes newHash patch.removed
    addedHash = hashCodes removedHash (V.map (.code) patch.added)
    hashChanges hash screen = foldl' hashChange (hash `addString` screen.code) screen.changes
    hashChange hash change = hash `addInt` fromEnum change.field `hashValueOf` change.from `hashValueOf` change.to

hashCodes :: Hash -> Vector Text -> Hash
hashCodes hash codes = V.foldl' addString (hash `addInt` V.length codes) codes

iteration :: Vector (Vector Screen) -> Word32 -> Word32
iteration snapshots seed
  | isProven older newer patch = hashValue (hashPatch patch)
  | otherwise = error "the patch does not lead to the new snapshot"
  where
    (from, step) = evalState ((,) <$> below nights <*> below (nights - 1)) (newRng seed)
    older = snapshots ! from
    newer = snapshots ! ((from + 1 + step) `rem` nights)
    patch = diff older newer

main :: IO ()
main = do
  snapshots <- prepared (V.generate nights makeSnapshot)
  run $ \i -> do
    everyNight <- opaque snapshots
    pure (iteration everyNight (fromIntegral i))
