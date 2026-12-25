module Lib.Pool
  ( Screen (..),
    categoryCount,
    cityCount,
    countries,
    venues,
    allTags,
    makePool,
    hourlyImpressions,
    hashScreen,
  )
where

import Control.DeepSeq (NFData)
import Control.Monad (replicateM)
import Control.Monad.State.Strict (State, evalState)
import Data.Bits ((.&.))
import Data.Text (Text)
import Data.Text qualified as T
import Data.Vector (Vector, (!))
import Data.Vector qualified as V
import Data.Vector.Unboxed qualified as U
import Data.Word (Word32)
import GHC.Generics (Generic)
import Lib
import Lib.Math (cos, sin)
import Prelude hiding (cos, sin)

-- | One digital screen in the fake inventory pool.
data Screen = Screen
  { id :: Int,
    code :: Text,
    name :: Text,
    country :: Text,
    city :: Text,
    lat :: Double,
    lon :: Double,
    venue :: Text,
    width :: Int,
    height :: Int,
    floorCents :: Int,
    weeklyImpressions :: Int,
    openHour :: Int,
    -- | Exclusive; at most 24.
    closeHour :: Int,
    -- | Bit @c@ is set if advertiser category @c@ may not run here.
    blockedCategories :: Int,
    tags :: [Text]
  }
  deriving stock (Eq, Generic, Show)

instance NFData Screen

categoryCount, cityCount :: Int
categoryCount = 24
cityCount = 120

countries, venues, allTags, syllables, streets :: Vector Text
countries = V.fromList ["AT", "BE", "DK", "EE", "ES", "FI", "FR", "GB", "IE", "NL", "NO", "SE"]
venues =
  V.fromList
    [ "airport", "bus_shelter", "cafe", "cinema", "gym", "mall", "metro", "office",
      "petrol", "pub", "rail", "retail", "stadium", "street", "supermarket", "university"
    ]
allTags =
  V.fromList
    [ "24h", "accessible", "atrium", "audio", "bright", "canopy", "central", "corner",
      "curved", "dimmed", "double", "eyelevel", "food", "footfall", "heritage", "highway",
      "indoor", "landmark", "leisure", "night", "outdoor", "park", "premium", "queue",
      "riverside", "roadside", "school", "seaside", "station", "tourist", "transit", "weekend"
    ]
syllables =
  V.fromList
    [ "bar", "cor", "dun", "el", "fen", "gar", "hol", "ing", "jor", "kir", "lun", "mar",
      "nor", "os", "pel", "quin", "ros", "sund", "tor", "ul", "ver", "wick", "yar", "zel"
    ]
streets =
  V.fromList
    [ "Harbour", "Station", "Market", "Church", "Mill", "Castle",
      "Bridge", "Garden", "King", "Queen", "North", "South"
    ]

sizes :: Vector (Int, Int)
sizes = V.fromList [(1080, 1920), (1920, 1080), (768, 1366), (1280, 720), (2160, 3840)]

data City = City {name :: Text, country :: Text, lat :: Double, lon :: Double}

pick :: Vector a -> State Rng a
pick from = (from !) <$> below (V.length from)

makeCities :: Vector City
makeCities = evalState (V.generateM cityCount makeCity) (newRng 7)
  where
    makeCity i = do
      name <- T.concat <$> replicateM 3 (pick syllables)
      lat <- float
      lon <- float
      pure
        City
          { name = T.toTitle (T.take 1 name) <> T.drop 1 name <> "-" <> T.show i,
            country = countries ! (i `rem` V.length countries),
            lat = 37 + lat * 28,
            lon = -9 + lon * 38
          }

-- | The same @count@ and @seed@ give the same pool in every language.
makePool :: Int -> Word32 -> Vector Screen
makePool count seed = evalState (V.generateM count (makeScreen . (+ 1))) (newRng seed)
  where
    cities = makeCities
    makeScreen :: Int -> State Rng Screen
    makeScreen number = do
      -- Squaring skews screens towards the first cities.
      u <- float
      let city = cities ! truncate (u * u * fromIntegral cityCount)
      angle <- (* (2 * pi)) <$> float
      distance <- (* 0.15) <$> float
      (width, height) <- pick sizes
      allDay <- (== 0) <$> below 4
      openHour <- if allDay then pure 0 else (5 +) <$> below 4
      street <- pick streets
      house <- (1 +) <$> below 300
      venue <- pick venues
      floorCents <- (50 +) <$> below 1950
      thousands <- below 1000
      weeklyImpressions <- (\n -> 500 + thousands * n) <$> below 400
      closeHour <- if openHour == 0 then pure 24 else (20 +) <$> below 5
      blocked <- replicateM 3 nextWord
      tags <- makeTags
      pure
        Screen
          { id = number,
            code = "SCR-" <> T.justifyRight 6 '0' (T.show number),
            name = street <> " Street " <> T.show house,
            country = city.country,
            city = city.name,
            lat = city.lat + distance * sin angle,
            lon = city.lon + distance * cos angle,
            venue,
            width,
            height,
            floorCents,
            weeklyImpressions,
            openHour,
            closeHour,
            blockedCategories = fromIntegral (foldl' (.&.) 0xffffff blocked),
            tags
          }

makeTags :: State Rng [Text]
makeTags = do
  start <- below 32
  count <- below 5
  pure [allTags ! ((start + k * 7) `rem` 32) | k <- [0 .. count - 1]]

-- | Expected impressions for each hour of the week, Monday 00:00 first; 0 while the screen is off.
hourlyImpressions :: Screen -> U.Vector Int
hourlyImpressions screen = evalState (U.generateM 168 impressions) (newRng (fromIntegral screen.id))
  where
    impressions h
      | hour < screen.openHour || hour >= screen.closeHour = pure 0
      | otherwise = do
          noise <- below 100
          pure (screen.weeklyImpressions * commute * weekend * (50 + noise) `quot` 50000)
      where
        hour = h `rem` 24
        commute = if hour == 8 || hour == 17 then 3 else 1
        weekend = if h >= 120 then 2 else 3

hashScreen :: Hash -> Screen -> Hash
hashScreen hash s = foldl' addInt (foldl' addFloat texts [s.lat, s.lon]) numbers
  where
    texts = foldl' addString (addInt hash s.id) ([s.code, s.name, s.country, s.city, s.venue] ++ s.tags)
    numbers = [s.width, s.height, s.floorCents, s.weeklyImpressions, s.openHour, s.closeHour, s.blockedCategories]
