module Catalogue
  ( Catalogue (..),
    Network (..),
    Contact (..),
    Site (..),
    Address (..),
    Panel (..),
    Rate (..),
    Daypart (..),
    Photo (..),
  )
where

import Data.Aeson
import Data.Text (Text)
import GHC.Generics (Generic)

data Catalogue = Catalogue {owner :: Text, generatedAt :: Int, networks :: [Network]}
  deriving stock (Generic)

data Network = Network {id :: Int, name :: Text, contact :: Contact, sites :: [Site]}
  deriving stock (Generic)

data Contact = Contact {email :: Text, phone :: Maybe Text}
  deriving stock (Generic)

data Site = Site
  { ref :: Text,
    address :: Address,
    venue :: Text,
    -- | Latitude and longitude in millionths of a degree.
    position :: (Int, Int),
    notes :: Maybe Text,
    panels :: [Panel]
  }
  deriving stock (Generic)

data Address = Address {street :: Text, zip :: Maybe Text, city :: Text, country :: Text}
  deriving stock (Generic)

data Panel = Panel
  { code :: Text,
    label :: Maybe Text,
    size :: (Int, Int),
    audio :: Bool,
    installed :: Maybe Text,
    -- | Opening and closing hour, Monday first.
    hours :: [(Int, Int)],
    rates :: [Rate],
    weekly :: Int,
    blocked :: [Int],
    tags :: [Text],
    photos :: Maybe [Photo]
  }
  deriving stock (Generic)

data Rate = Rate {daypart :: Daypart, cpm :: Int, minSpend :: Maybe Int}
  deriving stock (Generic)

data Daypart = Morning | Day | Evening | Night
  deriving stock (Bounded, Enum, Generic)

data Photo = Photo {url :: Text, width :: Int, height :: Int}
  deriving stock (Generic)

instance FromJSON Catalogue

instance FromJSON Network

instance FromJSON Contact

instance FromJSON Site

instance FromJSON Address

instance FromJSON Panel

instance FromJSON Rate

instance FromJSON Daypart where
  parseJSON = genericParseJSON daypartOptions

instance FromJSON Photo

instance ToJSON Catalogue where
  toEncoding = genericToEncoding defaultOptions

instance ToJSON Network where
  toEncoding = genericToEncoding defaultOptions

instance ToJSON Contact where
  toEncoding = genericToEncoding defaultOptions

instance ToJSON Site where
  toEncoding = genericToEncoding defaultOptions

instance ToJSON Address where
  toEncoding = genericToEncoding defaultOptions

-- | Without photos the member is missing; the other optional ones are null.
instance ToJSON Panel where
  toEncoding panel =
    pairs $
      "code" .= panel.code
        <> "label" .= panel.label
        <> "size" .= panel.size
        <> "audio" .= panel.audio
        <> "installed" .= panel.installed
        <> "hours" .= panel.hours
        <> "rates" .= panel.rates
        <> "weekly" .= panel.weekly
        <> "blocked" .= panel.blocked
        <> "tags" .= panel.tags
        <> foldMap ("photos" .=) panel.photos

instance ToJSON Rate where
  toEncoding = genericToEncoding defaultOptions

instance ToJSON Daypart where
  toEncoding = genericToEncoding daypartOptions

instance ToJSON Photo where
  toEncoding = genericToEncoding defaultOptions

daypartOptions :: Options
daypartOptions = defaultOptions {constructorTagModifier = camelTo2 '_'}
