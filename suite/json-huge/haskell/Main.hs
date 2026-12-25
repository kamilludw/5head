module Main (main) where

import Catalogue
import Control.Monad (filterM, replicateM)
import Control.Monad.State.Strict (State, evalState)
import Data.Aeson (eitherDecodeStrict, encode)
import Data.ByteString qualified as B
import Data.ByteString.Lazy qualified as L
import Data.List (unfoldr)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Vector (Vector, (!))
import Data.Vector qualified as V
import Lib
import Lib.Pool (Screen, makePool, venues)
import Lib.Pool qualified as Pool
import Report
import System.Exit (die)

sitesPerNetwork :: Int
sitesPerNetwork = 160

networkNames, labels, siteNotes :: Vector Text
networkNames =
  V.fromList
    [ "Nordlicht Außenwerbung", "Café Média", "Gebrüder \"Groß\" & Söhne", "Österreich Plakat",
      "Señal Urbana", "Tromsø Skjerm", "Big Screen 🎬 Co", "Škoda & Čapek"
    ]
labels =
  V.fromList
    [ "Foyer – north", "Główne wejście", "Lift \"B\"", "Quai n° 4",
      "Food court ☕", "Übergang Süd", "Rolltreppe ↑", "Kassen 1/2"
    ]
siteNotes =
  V.fromList
    [ "Ring \"Haus C\",\nthen ask for Zoë.", "Path: C:\\signage\\player", "Ladder needed\t(3 m)",
      "Clé à la réception", "Gate closes at 18:00", "Пропуск нужен"
    ]

pick :: Vector a -> State Rng a
pick from = (from !) <$> below (V.length from)

only :: Bool -> State Rng a -> State Rng (Maybe a)
only wanted value = if wanted then Just <$> value else pure Nothing

makeCatalogue :: Vector Screen -> State Rng Catalogue
makeCatalogue pool = do
  networks <- mapM makeNetwork (zip [1 ..] (unfoldr chunk pool))
  pure Catalogue {owner = "Überblick \"Alles\" \\ Tout", generatedAt = 1_798_000_000, networks}
  where
    chunk rest = if V.null rest then Nothing else Just (V.splitAt sitesPerNetwork rest)

makeNetwork :: (Int, Vector Screen) -> State Rng Network
makeNetwork (number, screens) = do
  name <- pick networkNames
  hasPhone <- (/= 0) <$> below 3
  phone <- only hasPhone (("+00 " <>) . T.show . (100_000 +) <$> below 900_000)
  sites <- mapM makeSite (V.toList screens)
  pure
    Network
      { id = number,
        name = T.concat [name, " ", T.show number],
        contact = Contact {email = T.concat ["sales", T.show number, "@example.com"], phone},
        sites
      }

makeSite :: Screen -> State Rng Site
makeSite screen = do
  hasZip <- (/= 0) <$> below 4
  zipCode <- only hasZip (T.show . (10_000 +) <$> below 90_000)
  hasNotes <- (== 0) <$> below 3
  notes <- only hasNotes (pick siteNotes)
  panelCount <- (1 +) <$> below 3
  panels <- mapM (makePanel screen) [1 .. panelCount]
  pure
    Site
      { ref = "SITE-" <> T.show screen.id,
        address = Address {street = screen.name, zip = zipCode, city = screen.city, country = screen.country},
        venue = screen.venue,
        position = (floor (screen.lat * 1_000_000), floor (screen.lon * 1_000_000)),
        notes,
        panels
      }

makePanel :: Screen -> Int -> State Rng Panel
makePanel screen number = do
  hasLabel <- (/= 0) <$> below 3
  label <- only hasLabel (pick labels)
  audio <- (== 0) <$> below 5
  hasDate <- (/= 0) <$> below 4
  installed <- only hasDate makeDate
  hours <- replicateM 7 ((,) <$> below 9 <*> ((18 +) <$> below 7))
  dayparts <- filterM (const ((/= 0) <$> below 4)) [minBound ..]
  rates <- mapM (makeRate screen) dayparts
  weekly <- (screen.weeklyImpressions +) <$> below 50_000
  blockedCount <- below 5
  blocked <- replicateM blockedCount (below 24)
  hasPhotos <- (/= 0) <$> below 3
  photos <- only hasPhotos $ do
    photoCount <- (1 +) <$> below 3
    mapM (makePhoto code) [1 .. photoCount]
  pure
    Panel
      { code,
        label,
        size = (screen.width, screen.height),
        audio,
        installed,
        hours,
        rates,
        weekly,
        blocked,
        tags = screen.tags,
        photos
      }
  where
    code = T.concat [screen.code, "-", T.show number]
    makeDate = do
      year <- (10 +) <$> below 16
      month <- (1 +) <$> below 9
      day <- (10 +) <$> below 19
      pure (T.concat ["20", T.show year, "-0", T.show month, "-", T.show day])

makeRate :: Screen -> Daypart -> State Rng Rate
makeRate screen daypart = do
  cpm <- (screen.floorCents +) <$> below 1500
  hasMinimum <- (/= 0) <$> below 2
  minSpend <- only hasMinimum (below 200_000)
  pure Rate {daypart, cpm, minSpend}

makePhoto :: Text -> Int -> State Rng Photo
makePhoto code number = do
  version <- below 1000
  width <- (\n -> 400 * (1 + n)) <$> below 4
  height <- (\n -> 300 * (1 + n)) <$> below 4
  let url = T.concat ["https://img.example.com/", code, "/", T.show number, ".jpg?v=", T.show version]
  pure Photo {url, width, height}

drawQuery :: State Rng Query
drawQuery = do
  minWeekly <- below 100_000
  excludedVenue <- pick venues
  budget <- below 100_000
  markupPct <- below 40
  pure Query {minWeekly, excludedVenue, budget, markupPct}

main :: IO ()
main = do
  source <- prepared (L.toStrict (encode (evalState (makeCatalogue (makePool 8000 1)) (newRng 2))))
  run $ \i -> do
    text <- opaque source
    catalogue <- either die pure (eitherDecodeStrict text)
    let query = evalState drawQuery (newRng (fromIntegral i))
        report = L.toStrict (encode (makeReport query catalogue))
    pure (hashValue (if i `rem` 8 == 7 then addBytes newHash report else addInt newHash (B.length report)))
