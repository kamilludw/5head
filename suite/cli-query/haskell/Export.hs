module Export
  ( Export (..),
    Screen (..),
    Place (..),
    Size (..),
    Booking (..),
    Status (..),
  )
where

import Data.Aeson (FromJSON (..), camelTo2, constructorTagModifier, defaultOptions, genericParseJSON)
import Data.Text (Text)
import GHC.Generics (Generic)

data Export = Export {network :: Text, exportedAt :: Text, screens :: [Screen]}
  deriving stock (Generic)

data Screen = Screen
  { code :: Text,
    name :: Text,
    place :: Place,
    venue :: Text,
    size :: Size,
    floorCents :: Int,
    weeklyImpressions :: Int,
    closedUntil :: Maybe Text,
    tags :: [Text],
    bookings :: [Booking]
  }
  deriving stock (Generic)

data Place = Place {country :: Text, city :: Text, lat :: Double, lon :: Double}
  deriving stock (Generic)

data Size = Size {width :: Int, height :: Int}
  deriving stock (Generic)

data Booking = Booking
  { campaign :: Text,
    advertiser :: Text,
    status :: Status,
    from :: Text,
    to :: Text,
    share :: Double,
    cpmCents :: Int
  }
  deriving stock (Generic)

data Status = Draft | Confirmed | Live | Cancelled
  deriving stock (Eq, Generic)

instance FromJSON Export

instance FromJSON Screen

instance FromJSON Place

instance FromJSON Size

instance FromJSON Booking

instance FromJSON Status where
  parseJSON = genericParseJSON defaultOptions {constructorTagModifier = camelTo2 '_'}
