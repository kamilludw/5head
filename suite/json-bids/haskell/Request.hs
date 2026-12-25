-- | The incoming dialect; fields the adapter has no use for are left out.
module Request
  ( BidRequest (..),
    Dooh (..),
    Publisher (..),
    Device (..),
    Geo (..),
    Source (..),
    SupplyChain (..),
    SupplyNode (..),
    Imp (..),
    Quantity (..),
    Video (..),
    Banner (..),
    Pmp (..),
    Deal (..),
  )
where

import Data.Aeson (FromJSON)
import Data.Text (Text)
import GHC.Generics (Generic)

data BidRequest = BidRequest
  { id :: Maybe Text,
    at :: Maybe Int,
    tmax :: Maybe Int,
    cur :: Maybe [Text],
    bcat :: Maybe [Text],
    badv :: Maybe [Text],
    test :: Maybe Int,
    dooh :: Maybe Dooh,
    device :: Maybe Device,
    imp :: Maybe [Imp],
    source :: Maybe Source
  }
  deriving stock (Generic)

data Dooh = Dooh
  { id :: Maybe Text,
    name :: Maybe Text,
    venuetype :: Maybe [Text],
    publisher :: Maybe Publisher
  }
  deriving stock (Generic)

newtype Publisher = Publisher {id :: Maybe Text}
  deriving stock (Generic)

data Device = Device {w :: Maybe Int, h :: Maybe Int, geo :: Maybe Geo}
  deriving stock (Generic)

data Geo = Geo {lat :: Maybe Int, lon :: Maybe Int, country :: Maybe Text, city :: Maybe Text}
  deriving stock (Generic)

newtype Source = Source {schain :: Maybe SupplyChain}
  deriving stock (Generic)

newtype SupplyChain = SupplyChain {nodes :: [SupplyNode]}
  deriving stock (Generic)

data SupplyNode = SupplyNode {asi :: Text, sid :: Text}
  deriving stock (Generic)

data Imp = Imp
  { id :: Text,
    bidfloor :: Maybe Int,
    bidfloorcur :: Maybe Text,
    dt :: Maybe Int,
    qty :: Maybe Quantity,
    video :: Maybe Video,
    banner :: Maybe Banner,
    pmp :: Maybe Pmp
  }
  deriving stock (Generic)

newtype Quantity = Quantity {multiplier :: Int}
  deriving stock (Generic)

data Video = Video
  { mimes :: [Text],
    minduration :: Maybe Int,
    maxduration :: Maybe Int,
    w :: Maybe Int,
    h :: Maybe Int
  }
  deriving stock (Generic)

data Banner = Banner {mimes :: [Text], w :: Maybe Int, h :: Maybe Int}
  deriving stock (Generic)

data Pmp = Pmp {private_auction :: Maybe Int, deals :: Maybe [Deal]}
  deriving stock (Generic)

data Deal = Deal {id :: Text, bidfloor :: Maybe Int, at :: Maybe Int, wseat :: Maybe [Text]}
  deriving stock (Generic)

instance FromJSON BidRequest

instance FromJSON Dooh

instance FromJSON Publisher

instance FromJSON Device

instance FromJSON Geo

instance FromJSON Source

instance FromJSON SupplyChain

instance FromJSON SupplyNode

instance FromJSON Imp

instance FromJSON Quantity

instance FromJSON Video

instance FromJSON Banner

instance FromJSON Pmp

instance FromJSON Deal
