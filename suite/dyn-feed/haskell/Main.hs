module Main (main) where

import Control.Monad (forM)
import Control.Monad.State.Strict (State, evalState)
import Data.Aeson
import Data.ByteString (ByteString)
import Data.ByteString qualified as B
import Data.Containers.ListUtils (nubOrd)
import Data.Text (Text)
import Data.Vector (Vector, (!))
import Data.Vector qualified as V
import Feeds
import GHC.Generics (Generic)
import Lib
import Lib.Pool (Screen (..), countries, makePool)
import Rules

-- | When the first snapshot was taken.
firstTaken :: Int
firstTaken = 1_798_020_000

snapshotCount :: Int
snapshotCount = 7

takenAt :: Int -> Int
takenAt s = firstTaken + s * 10_800

codes, teams, statuses, skus :: Vector Text
codes = V.fromList ["clear", "fair", "partly", "overcast", "drizzle", "showers", "sleet", "snow", "mist", "haze"]
teams = V.fromList ["Malmö FF", "Brighton & Hove", "Queen's Park", "Atlético", "Brøndby", "Köln", "Ajax", "Cork City"]
statuses = V.fromList ["live", "live", "scheduled", "scheduled", "scheduled", "final", "postponed", "suspended"]
skus =
  V.fromList
    [ "umbrella", "lemonade", "scarf", "flat-white", "poncho", "sun-cream",
      "gloves", "iced-tea", "boots", "cap", "muffin", "thermos"
    ]

-- The snapshots

pick :: Vector Text -> State Rng Text
pick from = (from !) <$> below (V.length from)

-- | Draws the value once in so many times.
oneIn :: Int -> State Rng a -> State Rng (Maybe a)
oneIn n draw = below n >>= \case
  0 -> Just <$> draw
  _ -> pure Nothing

drawSnapshot :: [Text] -> Int -> State Rng Snapshot
drawSnapshot cities s = do
  weather <- mapM (drawObservation now) (cities ++ cities)
  fixtures <- mapM (drawMatch now) [0 .. 199]
  stock <- mapM (drawStore now) (cities ++ everyTenth cities)
  prices <- sequence [drawPrice now country sku | country <- V.toList countries, sku <- V.toList skus]
  pure
    Snapshot
      { weather = text 0 (RawWeather weather),
        fixtures = text 1 (RawFixtures fixtures),
        stock = text 2 (RawStock stock),
        prices = text 3 (RawPrices prices)
      }
  where
    now = takenAt s
    text :: (ToJSON a) => Int -> a -> ByteString
    text feed raw = (if feed == s then B.dropEnd 2 else id) (B.toStrict (encode raw))
    everyTenth items = case splitAt 10 items of
      ([], _) -> []
      (first : _, others) -> first : everyTenth others

drawObservation :: Int -> Text -> State Rng RawObservation
drawObservation now city = do
  at <- (now -) <$> below 3600
  code <- pick codes
  tempDeci <-
    below 20 >>= \case
      0 -> pure Nothing
      1 -> pure (Just 9999)
      _ -> (\n -> Just (n - 120)) <$> below 480
  pure RawObservation {city, at, code, tempDeci}

drawMatch :: Int -> Int -> State Rng RawMatch
drawMatch now number = do
  country <- pick countries
  home <- pick teams
  away <- pick teams
  kickoff <- (now - 7200 +) <$> below 43_200
  status <- pick statuses
  hasNoScore <- (== 0) <$> below 4
  score <- if hasNoScore then pure Nothing else Just <$> (Score <$> below 5 <*> below 5)
  updatedAt <- (now -) <$> below 900
  pure RawMatch {id = number, country, home, away, kickoff, status, score, updatedAt}

drawStore :: Int -> Text -> State Rng RawStore
drawStore now city = do
  updatedAt <- (now -) <$> below 4500
  levels <- forM (V.toList skus) $ \sku -> do
    qty <- subtract 2 <$> below 40
    reserved <- oneIn 3 (below 8)
    pure RawLevel {sku, qty, reserved}
  pure RawStore {city, updatedAt, levels}

drawPrice :: Int -> Text -> Text -> State Rng RawPrice
drawPrice now country sku = do
  cents <- subtract 50 <$> below 3000
  listCents <- oneIn 2 ((1500 +) <$> below 2500)
  validUntil <- (now - 600 +) <$> below 20_000
  pure RawPrice {country, sku, cents, listCents, validUntil}

-- The iteration

data Document = Document {now :: Int, feeds :: [FeedState], decisions :: [Decision]}
  deriving stock (Generic)

instance ToJSON Document where
  toEncoding = genericToEncoding defaultOptions

data FeedState = FeedState {name :: Text, status :: Status, kept :: Int, rejected :: Int}
  deriving stock (Generic)

instance ToJSON FeedState where
  toEncoding = genericToEncoding defaultOptions

stateOf :: Text -> Feed a -> FeedState
stateOf name feed = FeedState {name, status = feed.status, kept = feed.kept, rejected = feed.rejected}

makeDocument :: Vector Screen -> Vector Snapshot -> Int -> Document
makeDocument pool snapshots i =
  Document
    { now,
      feeds =
        [ stateOf "weather" feeds.weather,
          stateOf "fixtures" feeds.fixtures,
          stateOf "stock" feeds.stock,
          stateOf "prices" feeds.prices
        ],
      decisions = [decide feeds now (campaigns ! ((screen.id + i) `rem` 4)) screen | screen <- V.toList pool]
    }
  where
    s = i `rem` snapshotCount
    now = takenAt s + evalState (below 1800) (newRng (fromIntegral i))
    feeds = loadFeeds (snapshots ! s)

main :: IO ()
main = do
  let screens = makePool 25_000 1
      cities = nubOrd (map (.city) (V.toList screens))
      snapshotAt s = evalState (drawSnapshot cities s) (newRng (fromIntegral (100 + s)))
  input <- prepared (screens, V.generate snapshotCount snapshotAt)
  run $ \i -> do
    (pool, snapshots) <- opaque input
    let text = B.toStrict (encode (makeDocument pool snapshots i))
    pure (hashValue (if i `rem` 8 == 7 then addBytes newHash text else addInt newHash (B.length text)))
