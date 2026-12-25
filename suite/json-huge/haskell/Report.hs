module Report (Query (..), Report, makeReport) where

import Catalogue
import Data.Aeson
import Data.Bits (setBit)
import Data.Foldable (fold)
import Data.HashMap.Strict (HashMap)
import Data.HashMap.Strict qualified as HashMap
import Data.List (sortOn)
import Data.List.NonEmpty (NonEmpty, nonEmpty)
import Data.Maybe (catMaybes, fromMaybe)
import Data.Ord (Down (..))
import Data.Text (Text)
import GHC.Generics (Generic)

data Query = Query {minWeekly :: Int, excludedVenue :: Text, budget :: Int, markupPct :: Int}

data Report = Report
  { owner :: Text,
    generatedAt :: Int,
    panels :: Int,
    weekly :: Int,
    countries :: [CountryGroup],
    networks :: [NetworkSummary]
  }
  deriving stock (Generic)

data CountryGroup = CountryGroup {country :: Text, panels :: Int, weekly :: Int, cities :: [CityGroup]}
  deriving stock (Generic)

data CityGroup = CityGroup {city :: Text, panels :: Int, weekly :: Int, venues :: [VenueGroup]}
  deriving stock (Generic)

data VenueGroup = VenueGroup
  { venue :: Text,
    panels :: Int,
    weekly :: Int,
    lowestCpm :: Maybe Int,
    highestCpm :: Maybe Int,
    items :: [Item]
  }
  deriving stock (Generic)

data Item = Item
  { id :: Text,
    title :: Maybe Text,
    network :: Int,
    site :: Text,
    street :: Text,
    zip :: Maybe Text,
    lat :: Int,
    lon :: Int,
    width :: Int,
    height :: Int,
    orientation :: Orientation,
    audio :: Bool,
    since :: Maybe Text,
    openHours :: Int,
    weekly :: Int,
    blockedMask :: Int,
    cpm :: Cpms,
    tags :: Maybe (NonEmpty Text),
    photo :: Maybe Text,
    notes :: Maybe Text
  }
  deriving stock (Generic)

data Orientation = Portrait | Landscape
  deriving stock (Generic)

data Cpms = Cpms {morning :: Maybe Int, day :: Maybe Int, evening :: Maybe Int, night :: Maybe Int}
  deriving stock (Generic)

data NetworkSummary = NetworkSummary
  { id :: Int,
    name :: Text,
    email :: Text,
    phone :: Maybe Text,
    sites :: Int,
    panels :: Int,
    weekly :: Int
  }
  deriving stock (Generic)

instance ToJSON Report where
  toEncoding = genericToEncoding options

instance ToJSON CountryGroup where
  toEncoding = genericToEncoding options

instance ToJSON CityGroup where
  toEncoding = genericToEncoding options

instance ToJSON VenueGroup where
  toEncoding = genericToEncoding options

instance ToJSON Item where
  toEncoding = genericToEncoding options

instance ToJSON Orientation where
  toEncoding = genericToEncoding options

instance ToJSON Cpms where
  toEncoding = genericToEncoding options

instance ToJSON NetworkSummary where
  toEncoding = genericToEncoding options

options :: Options
options = defaultOptions {omitNothingFields = True, constructorTagModifier = camelTo2 '_'}

type ByVenue = HashMap Text [Item]

type ByCity = HashMap Text ByVenue

type ByCountry = HashMap Text ByCity

-- | A site with the item made of one of its panels.
data Match = Match {site :: Site, item :: Item}

makeReport :: Query -> Catalogue -> Report
makeReport query catalogue =
  Report
    { owner = catalogue.owner,
      generatedAt = catalogue.generatedAt,
      panels = sum (map (.panels) countries),
      weekly = sum (map (.weekly) countries),
      countries,
      networks = sortOn (\network -> (Down network.weekly, network.id)) (map (uncurry summarise) matches)
    }
  where
    matches = [(network, matchesIn query network) | network <- catalogue.networks]
    byCountry = foldl' addMatch HashMap.empty (concatMap snd matches)
    countries = map (uncurry countryGroup) (sortedEntries byCountry)

matchesIn :: Query -> Network -> [Match]
matchesIn query network =
  [ Match {site, item = makeItem query network site panel}
  | site <- network.sites,
    site.venue /= query.excludedVenue,
    panel <- site.panels,
    panel.weekly >= query.minWeekly
  ]

addMatch :: ByCountry -> Match -> ByCountry
addMatch groups Match {site, item} =
  within site.address.country (within site.address.city (within site.venue (item :))) groups

-- | Changes one entry; it starts out empty.
within :: (Monoid value) => Text -> (value -> value) -> HashMap Text value -> HashMap Text value
within key change = HashMap.alter (Just . change . fold) key

summarise :: Network -> [Match] -> NetworkSummary
summarise network matches =
  NetworkSummary
    { id = network.id,
      name = network.name,
      email = network.contact.email,
      phone = network.contact.phone,
      sites = length network.sites,
      panels = length matches,
      weekly = sum [match.item.weekly | match <- matches]
    }

countryGroup :: Text -> ByCity -> CountryGroup
countryGroup country byCity =
  CountryGroup {country, panels = sum (map (.panels) cities), weekly = sum (map (.weekly) cities), cities}
  where
    cities = map (uncurry cityGroup) (sortedEntries byCity)

cityGroup :: Text -> ByVenue -> CityGroup
cityGroup city byVenue =
  CityGroup {city, panels = sum (map (.panels) venues), weekly = sum (map (.weekly) venues), venues}
  where
    venues = map (uncurry venueGroup) (sortedEntries byVenue)

venueGroup :: Text -> [Item] -> VenueGroup
venueGroup venue found =
  VenueGroup
    { venue,
      panels = length found,
      weekly = sum (map (.weekly) found),
      lowestCpm = minimum <$> cpms,
      highestCpm = maximum <$> cpms,
      items = sortOn (\item -> (Down item.weekly, item.id)) found
    }
  where
    cpms = nonEmpty (concatMap (prices . (.cpm)) found)
    prices cpm = catMaybes [cpm.morning, cpm.day, cpm.evening, cpm.night]

makeItem :: Query -> Network -> Site -> Panel -> Item
makeItem query network site panel =
  Item
    { id = panel.code,
      title = panel.label,
      network = network.id,
      site = site.ref,
      street = site.address.street,
      zip = site.address.zip,
      lat,
      lon,
      width,
      height,
      orientation = if height > width then Portrait else Landscape,
      audio = panel.audio,
      since = panel.installed,
      openHours = sum [close - open | (open, close) <- panel.hours],
      weekly = panel.weekly,
      blockedMask = foldl' setBit 0 panel.blocked,
      cpm = foldl' addRate Cpms {morning = Nothing, day = Nothing, evening = Nothing, night = Nothing} panel.rates,
      tags = nonEmpty panel.tags,
      photo = (.url) . largest <$> (panel.photos >>= nonEmpty),
      notes = site.notes
    }
  where
    (lat, lon) = site.position
    (width, height) = panel.size
    addRate cpms rate
      | fromMaybe 0 rate.minSpend > query.budget = cpms
      | otherwise = case rate.daypart of
          Morning -> cpms {morning = price}
          Day -> cpms {day = price}
          Evening -> cpms {evening = price}
          Night -> cpms {night = price}
      where
        price = Just $! rate.cpm * (100 + query.markupPct) `quot` 100

-- | The first of equals.
largest :: NonEmpty Photo -> Photo
largest = foldl1 (\best photo -> if pixels photo > pixels best then photo else best)
  where
    pixels photo = photo.width * photo.height

sortedEntries :: HashMap Text value -> [(Text, value)]
sortedEntries = sortOn fst . HashMap.toList
