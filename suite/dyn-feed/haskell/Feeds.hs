module Feeds
  ( Snapshot (..),
    RawWeather (..),
    RawObservation (..),
    RawFixtures (..),
    RawMatch (..),
    RawStock (..),
    RawStore (..),
    RawLevel (..),
    RawPrices (..),
    RawPrice (..),
    Score (..),
    Sky (..),
    Weather (..),
    Match (..),
    Stock (..),
    Price (..),
    Status (..),
    Feed (..),
    Feeds (..),
    loadFeeds,
  )
where

import Control.DeepSeq (NFData)
import Control.Monad (mfilter)
import Data.Aeson
import Data.ByteString (ByteString)
import Data.Char (toLower)
import Data.Foldable (fold)
import Data.HashMap.Strict (HashMap)
import Data.HashMap.Strict qualified as HashMap
import Data.List (partition, sortOn)
import Data.Maybe (fromMaybe)
import Data.Text (Text)
import GHC.Generics (Generic)

data Sky = Sun | Cloud | Rain | Snow | Fog
  deriving stock (Eq, Generic)

instance ToJSON Sky where
  toEncoding = genericToEncoding lowerCase

data Weather = Weather {at :: Int, sky :: Sky, tempDeci :: Int}

-- | Live if it has a score.
data Match = Match {id :: Int, at :: Int, home :: Text, away :: Text, kickoff :: Int, score :: Maybe Score}

data Stock = Stock {at :: Int, available :: HashMap Text Int}

data Price = Price {cents :: Int, wasCents :: Maybe Int, discountPct :: Int, validUntil :: Int}

data Status = Ok | Unavailable
  deriving stock (Generic)

instance ToJSON Status where
  toEncoding = genericToEncoding lowerCase

lowerCase :: Options
lowerCase = defaultOptions {constructorTagModifier = map toLower}

data Feed a = Feed {status :: Status, kept :: Int, rejected :: Int, byKey :: HashMap Text a}

emptyFeed :: Status -> Feed a
emptyFeed status = Feed {status, kept = 0, rejected = 0, byKey = HashMap.empty}

data Feeds = Feeds
  { weather :: Feed Weather,
    fixtures :: Feed [Match],
    stock :: Feed Stock,
    prices :: Feed (HashMap Text Price)
  }

-- The raw types are what the providers send.

newtype RawWeather = RawWeather {observations :: [RawObservation]}
  deriving stock (Generic)

data RawObservation = RawObservation {city :: Text, at :: Int, code :: Text, tempDeci :: Maybe Int}
  deriving stock (Generic)

newtype RawFixtures = RawFixtures {matches :: [RawMatch]}
  deriving stock (Generic)

data RawMatch = RawMatch
  { id :: Int,
    country :: Text,
    home :: Text,
    away :: Text,
    kickoff :: Int,
    status :: Text,
    score :: Maybe Score,
    updatedAt :: Int
  }
  deriving stock (Generic)

data Score = Score {home :: Int, away :: Int}
  deriving stock (Generic)

newtype RawStock = RawStock {stores :: [RawStore]}
  deriving stock (Generic)

data RawStore = RawStore {city :: Text, updatedAt :: Int, levels :: [RawLevel]}
  deriving stock (Generic)

data RawLevel = RawLevel {sku :: Text, qty :: Int, reserved :: Maybe Int}
  deriving stock (Generic)

newtype RawPrices = RawPrices {prices :: [RawPrice]}
  deriving stock (Generic)

data RawPrice = RawPrice
  { country :: Text,
    sku :: Text,
    cents :: Int,
    listCents :: Maybe Int,
    validUntil :: Int
  }
  deriving stock (Generic)

instance FromJSON RawWeather

instance FromJSON RawObservation

instance FromJSON RawFixtures

instance FromJSON RawMatch

instance FromJSON Score

instance FromJSON RawStock

instance FromJSON RawStore

instance FromJSON RawLevel

instance FromJSON RawPrices

instance FromJSON RawPrice

instance ToJSON RawWeather

instance ToJSON RawObservation

instance ToJSON RawFixtures

instance ToJSON RawMatch

instance ToJSON Score

instance ToJSON RawStock

instance ToJSON RawStore

instance ToJSON RawLevel

instance ToJSON RawPrices

instance ToJSON RawPrice

-- | The text of each feed.
data Snapshot = Snapshot
  { weather :: ByteString,
    fixtures :: ByteString,
    stock :: ByteString,
    prices :: ByteString
  }
  deriving stock (Generic)

instance NFData Snapshot

loadFeeds :: Snapshot -> Feeds
loadFeeds snapshot =
  Feeds
    { weather = load normaliseWeather snapshot.weather,
      fixtures = load normaliseFixtures snapshot.fixtures,
      stock = load normaliseStock snapshot.stock,
      prices = load normalisePrices snapshot.prices
    }

load :: (FromJSON raw) => (raw -> Feed a) -> ByteString -> Feed a
load normalise = maybe (emptyFeed Unavailable) normalise . decodeStrict

reject :: Feed a -> Feed a
reject feed = feed {rejected = feed.rejected + 1}

-- | Counts a record, which may change what is known.
keep :: (HashMap Text a -> HashMap Text a) -> Feed a -> Feed a
keep change feed = feed {kept = feed.kept + 1, byKey = change feed.byKey}

-- | The newest report wins, the earlier record on a tie.
insertNewer :: (a -> Int) -> Text -> a -> HashMap Text a -> HashMap Text a
insertNewer timeOf = HashMap.insertWith (\new known -> if timeOf known < timeOf new then new else known)

skyOf :: Text -> Maybe Sky
skyOf code = case code of
  "clear" -> Just Sun
  "fair" -> Just Sun
  "partly" -> Just Cloud
  "overcast" -> Just Cloud
  "drizzle" -> Just Rain
  "showers" -> Just Rain
  "sleet" -> Just Snow
  "snow" -> Just Snow
  "mist" -> Just Fog
  _ -> Nothing

normaliseWeather :: RawWeather -> Feed Weather
normaliseWeather raw = foldl' observe (emptyFeed Ok) raw.observations
  where
    observe feed RawObservation {city, at, code, tempDeci = measured} = case (skyOf code, measured) of
      (Just sky, Just tempDeci)
        | abs tempDeci <= 600 -> keep (insertNewer (.at) city Weather {at, sky, tempDeci}) feed
      _ -> reject feed

normaliseFixtures :: RawFixtures -> Feed [Match]
normaliseFixtures raw = Feed {status, kept, rejected, byKey = HashMap.map (sortOn (\m -> (m.kickoff, m.id))) byKey}
  where
    Feed {status, kept, rejected, byKey} = foldl' schedule (emptyFeed Ok) raw.matches
    schedule feed match = case (match.status, match.score) of
      ("final", _) -> feed
      ("postponed", _) -> feed
      ("live", Just score) -> insert match (Just score) feed
      ("scheduled", _) -> insert match Nothing feed
      _ -> reject feed
    insert RawMatch {id = number, country, home, away, kickoff, updatedAt} score =
      keep (HashMap.insertWith (++) country [Match {id = number, at = updatedAt, home, away, kickoff, score}])

normaliseStock :: RawStock -> Feed Stock
normaliseStock raw = foldl' report (emptyFeed Ok) raw.stores
  where
    report feed RawStore {city, updatedAt, levels} =
      Feed
        { status = feed.status,
          kept = feed.kept + length valid,
          rejected = feed.rejected + length invalid,
          byKey = insertNewer (.at) city Stock {at = updatedAt, available} feed.byKey
        }
      where
        (valid, invalid) = partition (\level -> level.qty >= 0) levels
        available = HashMap.fromList [(level.sku, max 0 (level.qty - fromMaybe 0 level.reserved)) | level <- valid]

normalisePrices :: RawPrices -> Feed (HashMap Text Price)
normalisePrices raw = foldl' offer (emptyFeed Ok) raw.prices
  where
    offer feed RawPrice {country, sku, cents, listCents, validUntil}
      | cents <= 0 = reject feed
      | otherwise = keep (HashMap.alter (Just . HashMap.insert sku price . fold) country) feed
      where
        wasCents = mfilter (> cents) listCents
        discountPct = maybe 0 (\was -> (was - cents) * 100 `quot` was) wasCents
        price = Price {cents, wasCents, discountPct, validUntil}
