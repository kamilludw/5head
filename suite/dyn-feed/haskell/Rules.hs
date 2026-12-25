module Rules (Campaign, campaigns, Decision, decide) where

import Control.Applicative ((<|>))
import Control.Monad.State.Strict (State, runState, state)
import Data.Aeson
import Data.Foldable (find)
import Data.HashMap.Strict qualified as HashMap
import Data.Maybe (isJust, isNothing, listToMaybe)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Vector (Vector)
import Data.Vector qualified as V
import Feeds
import GHC.Generics (Generic)
import Lib.Pool (Screen (..))

data Condition
  = SkyIn [Sky]
  | -- | From the first to below the second.
    Temperature Int Int
  | MatchLive
  | MatchSoon
  | InStock Int
  | DiscountOf Int
  | -- | From the first to below the second.
    Hours Int Int
  | VenueIn [Text]

data Variant = Variant {id :: Text, conditions :: [Condition]}

data Campaign = Campaign
  { id :: Text,
    sku :: Text,
    maxAge :: MaxAge,
    -- | In order of preference.
    variants :: [Variant],
    -- | The variant that has no conditions.
    fallback :: Text
  }

-- | Seconds.
data MaxAge = MaxAge {weather :: Int, fixtures :: Int, stock :: Int}

data Decision = Decision
  { screen :: Text,
    campaign :: Text,
    variant :: Text,
    rank :: Int,
    show :: Shown,
    stale :: [Text],
    until :: Int
  }
  deriving stock (Generic)

instance ToJSON Decision where
  toEncoding = genericToEncoding defaultOptions

data Shown = Shown
  { city :: Text,
    sky :: Maybe Sky,
    tempDeci :: Maybe Int,
    match :: Maybe Text,
    available :: Maybe Int,
    cents :: Maybe Int,
    wasCents :: Maybe Int
  }
  deriving stock (Generic)

instance ToJSON Shown where
  toEncoding = genericToEncoding defaultOptions {omitNothingFields = True}

campaigns :: Vector Campaign
campaigns =
  V.fromList
    [ Campaign
        { id = "rainwear",
          sku = "umbrella",
          maxAge = MaxAge {weather = 3600, fixtures = 900, stock = 7200},
          variants =
            [ Variant "rain-deal" [SkyIn [Rain, Snow], InStock 5, DiscountOf 20],
              Variant "rain-nearby" [SkyIn [Rain, Snow], InStock 1],
              Variant "grey-commute" [SkyIn [Cloud, Fog], VenueIn ["bus_shelter", "metro", "rail", "street"]],
              Variant "dry-deal" [DiscountOf 30],
              Variant "cold-snap" [Temperature (-600) 50]
            ],
          fallback = "brand"
        },
      Campaign
        { id = "cold-drinks",
          sku = "lemonade",
          maxAge = MaxAge {weather = 5400, fixtures = 600, stock = 3600},
          variants =
            [ Variant "heatwave" [Temperature 280 600, InStock 10],
              Variant "sunny-match" [SkyIn [Sun], MatchLive],
              Variant "warm-deal" [Temperature 200 600, DiscountOf 15],
              Variant "evening" [Hours 17 23, VenueIn ["cinema", "mall", "pub", "stadium"]],
              Variant "in-stock" [InStock 20]
            ],
          fallback = "brand"
        },
      Campaign
        { id = "match-day",
          sku = "scarf",
          maxAge = MaxAge {weather = 7200, fixtures = 1800, stock = 7200},
          variants =
            [ Variant "live-score" [MatchLive, VenueIn ["gym", "metro", "pub", "stadium", "street"]],
              Variant "kick-off-soon" [MatchSoon, InStock 1],
              Variant "cold-stand" [Temperature (-600) 80, InStock 1],
              Variant "after-work" [Hours 16 20, DiscountOf 10]
            ],
          fallback = "brand"
        },
      Campaign
        { id = "coffee",
          sku = "flat-white",
          maxAge = MaxAge {weather = 1800, fixtures = 1200, stock = 5400},
          variants =
            [ Variant "frosty" [Temperature (-600) 30, Hours 5 20],
              Variant "rainy-break" [SkyIn [Rain, Fog], VenueIn ["office", "retail", "university"]],
              Variant "half-time" [MatchLive, VenueIn ["pub", "stadium"]],
              Variant "offer" [DiscountOf 25, InStock 1],
              Variant "morning" [Hours 5 11]
            ],
          fallback = "brand"
        }
    ]

hourSeconds, soonSeconds :: Int
hourSeconds = 3600
soonSeconds = 4 * hourSeconds

utcOffset :: Text -> Int
utcOffset country
  | country `elem` ["GB", "IE"] = 0
  | country `elem` ["EE", "FI"] = 2
  | otherwise = 1

-- | What a rule may look at, with stale data already gone.
data Live = Live
  { now :: Int,
    hour :: Int,
    venue :: Text,
    weather :: Maybe Weather,
    match :: Maybe Match,
    available :: Maybe Int,
    price :: Maybe Price
  }

-- | When the data accepted so far expires, and the feeds whose data had expired, the last one first.
data Freshness = Freshness {until :: Int, stale :: [Text]}

-- | Drops the data of a feed if it has expired.
fresh :: Int -> Text -> (a -> Int) -> Maybe a -> State Freshness (Maybe a)
fresh _ _ _ Nothing = pure Nothing
fresh now feed expiryOf (Just found) = state accept
  where
    expiry = expiryOf found
    accept Freshness {until = earliest, stale}
      | expiry <= now = (Nothing, Freshness {until = earliest, stale = feed : stale})
      | otherwise = (Just found, Freshness {until = min earliest expiry, stale})

lookUp :: Feeds -> Int -> Campaign -> Screen -> State Freshness Live
lookUp feeds now campaign screen = do
  weather <- fresh now "weather" (\w -> w.at + maxAge.weather) (HashMap.lookup screen.city feeds.weather.byKey)
  match <-
    fresh now "fixtures" (\m -> m.at + maxAge.fixtures) $
      HashMap.lookup screen.country feeds.fixtures.byKey >>= currentMatch now
  stock <- fresh now "stock" (\s -> s.at + maxAge.stock) (HashMap.lookup screen.city feeds.stock.byKey)
  price <-
    fresh now "prices" (.validUntil) $
      HashMap.lookup screen.country feeds.prices.byKey >>= HashMap.lookup campaign.sku
  pure
    Live
      { now,
        hour = (now `quot` hourSeconds + utcOffset screen.country) `rem` 24,
        venue = screen.venue,
        weather,
        match,
        available = stock >>= HashMap.lookup campaign.sku . (.available),
        price
      }
  where
    maxAge = campaign.maxAge

-- | The first live match, or else the next one to kick off.
currentMatch :: Int -> [Match] -> Maybe Match
currentMatch now matches = find (isJust . (.score)) matches <|> find (\m -> m.kickoff > now) matches

holds :: Live -> Condition -> Bool
holds live = \case
  SkyIn skies -> any (\w -> w.sky `elem` skies) live.weather
  Temperature from to -> any (\w -> from <= w.tempDeci && w.tempDeci < to) live.weather
  MatchLive -> any (isJust . (.score)) live.match
  MatchSoon -> any (\m -> isNothing m.score && m.kickoff - live.now <= soonSeconds) live.match
  InStock least -> any (>= least) live.available
  DiscountOf least -> any (\p -> p.discountPct >= least) live.price
  Hours from to -> from <= live.hour && live.hour < to
  VenueIn venues -> live.venue `elem` venues

decide :: Feeds -> Int -> Campaign -> Screen -> Decision
decide feeds now campaign screen =
  Decision
    { screen = screen.code,
      campaign = campaign.id,
      variant = maybe campaign.fallback (.id) (listToMaybe matching),
      rank = length passedOver,
      show =
        Shown
          { city = screen.city,
            sky = (.sky) <$> live.weather,
            tempDeci = (.tempDeci) <$> live.weather,
            match = describe <$> live.match,
            available = live.available,
            cents = (.cents) <$> live.price,
            wasCents = live.price >>= (.wasCents)
          },
      stale = reverse freshness.stale,
      until = freshness.until
    }
  where
    nextHour = (now `quot` hourSeconds + 1) * hourSeconds
    (live, freshness) = runState (lookUp feeds now campaign screen) Freshness {until = nextHour, stale = []}
    (passedOver, matching) = break (all (holds live) . (.conditions)) campaign.variants

describe :: Match -> Text
describe m = case m.score of
  Just score -> T.concat [m.home, " ", T.show score.home, "–", T.show score.away, " ", m.away]
  Nothing -> T.concat [m.home, " v ", m.away]
