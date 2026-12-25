module Translate (PartnerRequest, Rejection, translate) where

import Control.Monad (guard)
import Data.Aeson
import Data.ByteString (ByteString)
import Data.Foldable (asum)
import Data.List (nub)
import Data.Maybe (fromMaybe, isJust, listToMaybe, mapMaybe)
import Data.Text (Text)
import Data.Text qualified as T
import GHC.Generics (Generic)
import Request hiding (Video)

-- | The outgoing dialect.
data PartnerRequest = PartnerRequest
  { requestId :: Text,
    receivedAt :: Int,
    respondBy :: Int,
    auction :: Auction,
    currency :: Text,
    test :: Bool,
    screen :: Screen,
    spots :: [Spot],
    blocked :: Blocked,
    sellers :: [Text],
    totals :: Totals
  }
  deriving stock (Generic)

data Auction = FirstPrice | SecondPrice | Fixed
  deriving stock (Generic)

data Screen = Screen
  { code :: Text,
    name :: Maybe Text,
    publisher :: Maybe Text,
    venue :: Text,
    country :: Maybe Text,
    city :: Maybe Text,
    lat :: Maybe Int,
    lon :: Maybe Int,
    resolution :: Maybe Text,
    orientation :: Maybe Orientation
  }
  deriving stock (Generic)

data Orientation = Portrait | Landscape
  deriving stock (Generic)

data Spot = Spot
  { spot :: Text,
    media :: Media,
    mimes :: [Text],
    seconds :: (Int, Int),
    floorMicros :: Int,
    impressionsMilli :: Int,
    playAt :: Int,
    open :: Bool,
    deals :: [PartnerDeal]
  }
  deriving stock (Generic)

data Media = Video | Image
  deriving stock (Generic)

data PartnerDeal = PartnerDeal {deal :: Text, floorMicros :: Int, pricing :: Auction, seats :: [Text]}
  deriving stock (Generic)

data Blocked = Blocked {categories :: [Text], advertisers :: [Text]}
  deriving stock (Generic)

data Totals = Totals {spots :: Int, impressionsMilli :: Int, minSpendMicros :: Int}
  deriving stock (Generic)

data Reason
  = Malformed
  | MissingId
  | MissingScreen
  | TimeoutTooShort
  | UnsupportedAuction
  | UnsupportedCurrency
  | UnknownVenue
  | NoUsableSpot
  deriving stock (Generic)

data Rejection = Rejection {requestId :: Maybe Text, rejected :: Reason}
  deriving stock (Generic)

instance ToJSON PartnerRequest where
  toEncoding = genericToEncoding options

instance ToJSON Auction where
  toEncoding = genericToEncoding options

instance ToJSON Screen where
  toEncoding = genericToEncoding options

instance ToJSON Orientation where
  toEncoding = genericToEncoding options

instance ToJSON Spot where
  toEncoding = genericToEncoding options

instance ToJSON Media where
  toEncoding = genericToEncoding options

instance ToJSON PartnerDeal where
  toEncoding = genericToEncoding options

instance ToJSON Blocked where
  toEncoding = genericToEncoding options

instance ToJSON Totals where
  toEncoding = genericToEncoding options

instance ToJSON Reason where
  toEncoding = genericToEncoding options

instance ToJSON Rejection where
  toEncoding = genericToEncoding options

options :: Options
options = defaultOptions {omitNothingFields = True, constructorTagModifier = camelTo2 '_'}

minTimeoutMs, networkMarginMs, defaultFloorMicros :: Int
minTimeoutMs = 80
networkMarginMs = 20
defaultFloorMicros = 500_000

-- | Takes the text and the time it was received at.
translate :: ByteString -> Int -> Either Rejection PartnerRequest
translate text receivedAt = do
  request <- decodeStrict @BidRequest text `orElse` Rejection {requestId = Nothing, rejected = Malformed}
  requestId <- request.id `orElse` Rejection {requestId = Nothing, rejected = MissingId}
  let orReject :: Maybe a -> Reason -> Either Rejection a
      orReject value rejected = value `orElse` Rejection {requestId = Just requestId, rejected}
      unlessReject isFine rejected = (if isFine then Just () else Nothing) `orReject` rejected
  dooh <- request.dooh `orReject` MissingScreen
  code <- dooh.id `orReject` MissingScreen
  let timeout = fromMaybe 300 request.tmax
  unlessReject (timeout >= minTimeoutMs) TimeoutTooShort
  auction <- auctionOf (fromMaybe 2 request.at) `orReject` UnsupportedAuction
  let currency = fromMaybe "EUR" (request.cur >>= listToMaybe)
  unlessReject (isJust (eurRate currency)) UnsupportedCurrency
  venue <- listToMaybe (mapMaybe venueOf (fromMaybe [] dooh.venuetype)) `orReject` UnknownVenue
  let usable = [(imp, spot) | imp <- fromMaybe [] request.imp, Just spot <- [makeSpot auction currency receivedAt imp]]
      spots = map snd usable
      size = asum ((request.device >>= deviceSize) : map (impSize . fst) usable)
      geo = request.device >>= (.geo)
      nodes = maybe [] (.nodes) (request.source >>= (.schain))
  unlessReject (not (null spots)) NoUsableSpot
  pure
    PartnerRequest
      { requestId,
        receivedAt,
        respondBy = receivedAt + timeout - networkMarginMs,
        auction,
        currency = "EUR",
        test = request.test == Just 1,
        screen =
          Screen
            { code,
              name = dooh.name,
              publisher = dooh.publisher >>= (.id),
              venue,
              country = geo >>= (.country) >>= countryOf,
              city = geo >>= (.city),
              lat = geo >>= (.lat),
              lon = geo >>= (.lon),
              resolution = fst <$> size,
              orientation = snd <$> size
            },
        spots,
        blocked =
          Blocked
            { categories = blockedCategories (fromMaybe [] request.bcat),
              advertisers = fromMaybe [] request.badv
            },
        sellers = [T.concat [node.asi, "/", node.sid] | node <- nodes],
        totals =
          Totals
            { spots = length spots,
              impressionsMilli = sum [spot.impressionsMilli | spot <- spots],
              minSpendMicros = sum [scale spot.floorMicros spot.impressionsMilli | spot <- spots]
            }
      }

orElse :: Maybe a -> error -> Either error a
orElse value problem = maybe (Left problem) Right value

deviceSize :: Device -> Maybe (Text, Orientation)
deviceSize device = sizeOf device.w device.h

impSize :: Imp -> Maybe (Text, Orientation)
impSize imp = case (imp.video, imp.banner) of
  (Just video, _) -> sizeOf video.w video.h
  (Nothing, Just banner) -> sizeOf banner.w banner.h
  (Nothing, Nothing) -> Nothing

sizeOf :: Maybe Int -> Maybe Int -> Maybe (Text, Orientation)
sizeOf width height = describe <$> width <*> height
  where
    describe w h = (T.concat [T.show w, "x", T.show h], if h > w then Portrait else Landscape)

-- | 'Nothing' if the spot is not usable.
makeSpot :: Auction -> Text -> Int -> Imp -> Maybe Spot
makeSpot auction currency receivedAt imp = do
  (media, mimes, seconds) <- case (imp.video, imp.banner) of
    (Just video, _) -> Just (Video, video.mimes, (fromMaybe 5 video.minduration, fromMaybe 15 video.maxduration))
    (Nothing, Just banner) -> Just (Image, banner.mimes, (5, 15))
    (Nothing, Nothing) -> Nothing
  rate <- eurRate (fromMaybe currency imp.bidfloorcur)
  guard (all (>= 0) imp.bidfloor && uncurry (<=) seconds)
  let floorMicros = maybe defaultFloorMicros (`scale` rate) imp.bidfloor
  pure
    Spot
      { spot = imp.id,
        media,
        mimes,
        seconds,
        floorMicros,
        impressionsMilli = maybe 1000 (.multiplier) imp.qty,
        playAt = maybe (receivedAt + 60_000) (* 1000) imp.dt,
        open = (imp.pmp >>= (.private_auction)) /= Just 1,
        deals = map (makeDeal auction rate floorMicros) (fromMaybe [] (imp.pmp >>= (.deals)))
      }

makeDeal :: Auction -> Int -> Int -> Deal -> PartnerDeal
makeDeal auction rate spotFloor deal =
  PartnerDeal
    { deal = deal.id,
      floorMicros = maybe spotFloor (`scale` rate) deal.bidfloor,
      pricing = fromMaybe auction (deal.at >>= auctionOf),
      seats = fromMaybe [] deal.wseat
    }

-- | @a * b / 1_000_000@, rounded down for positive numbers.
scale :: Int -> Int -> Int
scale a b = a * b `quot` 1_000_000

blockedCategories :: [Text] -> [Text]
blockedCategories = nub . mapMaybe (categoryOf . T.takeWhile (/= '-'))

auctionOf :: Int -> Maybe Auction
auctionOf = \case
  1 -> Just FirstPrice
  2 -> Just SecondPrice
  3 -> Just Fixed
  _ -> Nothing

eurRate :: Text -> Maybe Int
eurRate = \case
  "EUR" -> Just 1_000_000
  "GBP" -> Just 1_172_000
  "DKK" -> Just 134_000
  "NOK" -> Just 85_300
  "SEK" -> Just 88_100
  _ -> Nothing

venueOf :: Text -> Maybe Text
venueOf = \case
  "transit.airports" -> Just "airport"
  "transit.buses.shelter" -> Just "bus_shelter"
  "transit.subway" -> Just "metro"
  "transit.train_stations" -> Just "rail"
  "retail.gas_stations" -> Just "petrol"
  "retail.grocery" -> Just "supermarket"
  "retail.malls" -> Just "mall"
  "retail.convenience" -> Just "retail"
  "outdoor.urban_panels" -> Just "street"
  "health.gyms" -> Just "gym"
  "education.colleges" -> Just "university"
  "office.lobbies" -> Just "office"
  "leisure.bars" -> Just "pub"
  "leisure.cafes" -> Just "cafe"
  "leisure.cinemas" -> Just "cinema"
  "leisure.stadiums" -> Just "stadium"
  _ -> Nothing

countryOf :: Text -> Maybe Text
countryOf = \case
  "AUT" -> Just "AT"
  "BEL" -> Just "BE"
  "DNK" -> Just "DK"
  "EST" -> Just "EE"
  "ESP" -> Just "ES"
  "FIN" -> Just "FI"
  "FRA" -> Just "FR"
  "GBR" -> Just "GB"
  "IRL" -> Just "IE"
  "NLD" -> Just "NL"
  "NOR" -> Just "NO"
  "SWE" -> Just "SE"
  _ -> Nothing

categoryOf :: Text -> Maybe Text
categoryOf = \case
  "IAB7" -> Just "health"
  "IAB8" -> Just "alcohol"
  "IAB9" -> Just "gambling"
  "IAB11" -> Just "politics"
  "IAB14" -> Just "dating"
  "IAB23" -> Just "religion"
  "IAB25" -> Just "adult"
  _ -> Nothing
