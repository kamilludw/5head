module Main (main) where

import Data.Aeson (eitherDecodeFileStrict)
import Data.ByteString.Builder (hPutBuilder)
import Data.HashMap.Strict (HashMap)
import Data.HashMap.Strict qualified as HashMap
import Data.HashSet (HashSet)
import Data.HashSet qualified as HashSet
import Data.List (sort, sortOn)
import Data.Ord (Down (..))
import Data.Text (Text)
import Data.Text qualified as T
import Export
import Json
import System.Environment (getArgs)
import System.Exit (die)
import System.IO (stdout)

firstDay, lastDay :: Text
firstDay = "2026-11-01"
lastDay = "2026-11-30"

minWeekly, maxGroups, topScreens :: Int
minWeekly = 5000
maxGroups = 40
topScreens = 3

data ScreenResult = ScreenResult {screen :: Screen, bookings :: Int, revenueCents :: Int}

data Group = Group
  { bookings :: Int,
    impressions :: Int,
    revenueCents :: Int,
    campaigns :: HashSet Text,
    advertisers :: HashSet Text,
    screens :: [ScreenResult]
  }

instance Semigroup Group where
  a <> b =
    Group
      { bookings = a.bookings + b.bookings,
        impressions = a.impressions + b.impressions,
        revenueCents = a.revenueCents + b.revenueCents,
        campaigns = a.campaigns <> b.campaigns,
        advertisers = a.advertisers <> b.advertisers,
        screens = a.screens <> b.screens
      }

isWanted :: Screen -> Bool
isWanted screen =
  isBetween 45 62 screen.place.lat
    && isBetween (-5) 25 screen.place.lon
    && "dimmed" `notElem` screen.tags
    && screen.weeklyImpressions >= minWeekly
    && all (< firstDay) screen.closedUntil
  where
    isBetween low high x = low <= x && x <= high

counts :: Screen -> Booking -> Bool
counts screen booking =
  (booking.status == Confirmed || booking.status == Live)
    && booking.from <= lastDay
    && booking.to >= firstDay
    && booking.cpmCents >= screen.floorCents

-- | What the bookings earn that count; 'Nothing' if none does.
earnings :: Screen -> Maybe Group
earnings screen = case filter (counts screen) screen.bookings of
  [] -> Nothing
  booked ->
    Just
      Group
        { bookings = length booked,
          impressions = sum (map impressionsOf booked),
          revenueCents,
          campaigns = HashSet.fromList (map (.campaign) booked),
          advertisers = HashSet.fromList (map (.advertiser) booked),
          screens = [ScreenResult {screen, bookings = length booked, revenueCents}]
        }
    where
      revenueCents = sum [impressionsOf booking * booking.cpmCents `quot` 1000 | booking <- booked]
  where
    impressionsOf booking = truncate (fromIntegral screen.weeklyImpressions * booking.share)

-- | By country and venue.
groupScreens :: [Screen] -> HashMap (Text, Text) Group
groupScreens = foldl' add HashMap.empty . filter isWanted
  where
    add groups screen = case earnings screen of
      Nothing -> groups
      Just group -> HashMap.insertWith (<>) (screen.place.country, screen.venue) group groups

report :: Export -> Json
report export =
  Object
    [ ("network", Text export.network),
      ("exportedAt", Text export.exportedAt),
      ("period", Object [("from", Text firstDay), ("to", Text lastDay)]),
      ("screens", total (\group -> length group.screens)),
      ("bookings", total (.bookings)),
      ("revenueCents", total (.revenueCents)),
      ("groups", List (map reportGroup (take maxGroups groups)))
    ]
  where
    groups = sortOn (\(place, group) -> (Down group.revenueCents, place)) (HashMap.toList (groupScreens export.screens))
    total number = Int (sum (map (number . snd) groups))

reportGroup :: ((Text, Text), Group) -> Json
reportGroup ((country, venue), group) =
  Object
    [ ("country", Text country),
      ("venue", Text venue),
      ("screens", Int (length group.screens)),
      ("bookings", Int group.bookings),
      ("impressions", Int group.impressions),
      ("revenueCents", Int group.revenueCents),
      ("campaigns", Int (HashSet.size group.campaigns)),
      ("advertisers", List (map Text (sort (HashSet.toList group.advertisers)))),
      ("top", List (map reportScreen (take topScreens (sortOn rank group.screens))))
    ]
  where
    rank result = (Down result.revenueCents, result.screen.code)

reportScreen :: ScreenResult -> Json
reportScreen result =
  Object
    [ ("code", Text result.screen.code),
      ("name", Text result.screen.name),
      ("city", Text result.screen.place.city),
      ("size", Text (T.concat [T.show size.width, "x", T.show size.height])),
      ("bookings", Int result.bookings),
      ("revenueCents", Int result.revenueCents)
    ]
  where
    size = result.screen.size

main :: IO ()
main = do
  args <- getArgs
  case args of
    path : _ -> do
      export <- eitherDecodeFileStrict path >>= either die pure
      hPutBuilder stdout (pretty (report export) <> "\n")
    [] -> die "usage: cli-query <file>"
