-- | What the three stages do with a batch of plays.
module Stages
  ( blockLines,
    campaignCount,
    campaignName,
    sign,
    formatSignature,
    Tables,
    makeTables,
    Batch,
    Play,
    EnrichedPlay,
    parseBlock,
    enrich,
    Rejects (..),
    PlaceTotals (..),
    LastPlay (..),
    CampaignTotals (..),
    Totals (..),
    emptyTotals,
    addBatch,
  )
where

import Control.DeepSeq (NFData)
import Control.Monad.State.Strict (State, evalState)
import Data.Bits (shiftR, (.&.))
import Data.Char (intToDigit)
import Data.Foldable (toList)
import Data.HashMap.Strict (HashMap)
import Data.HashMap.Strict qualified as HashMap
import Data.HashSet (HashSet)
import Data.HashSet qualified as HashSet
import Data.Maybe (fromMaybe)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Read (decimal)
import Data.Vector qualified as Boxed
import Data.Vector.Strict (Vector, (!))
import Data.Vector.Strict qualified as V
import Data.Vector.Unboxed qualified as U
import Data.Word (Word32)
import GHC.Generics (Generic)
import Lib
import Lib.Pool

blockLines, campaignCount :: Int
blockLines = 500
campaignCount = 400

advertisers, dayparts :: Vector Text
advertisers =
  V.fromList
    [ "Burger Barn", "City Theatre", "Fjord Water", "Lumen Energy", "Nordic Air",
      "Oak Bank", "Pixel Phones", "Swift Parcels", "Tiger Cola", "Vela Optics"
    ]
dayparts = V.fromList ["night", "morning", "day", "evening"]

campaignName :: Int -> Text
campaignName number = "cmp-" <> T.justifyRight 3 '0' (T.show number)

-- | The signature of a play with this screen, campaign, time and duration.
sign :: Text -> Text -> Int -> Int -> Word32
sign screen campaign time shownMs = hashValue (newHash `addString` screen `addString` campaign `addInt` time `addInt` shownMs)

-- | Eight hexadecimal digits.
formatSignature :: Word32 -> Text
formatSignature signature = T.pack [intToDigit (fromIntegral (signature `shiftR` place .&. 15)) | place <- [28, 24 .. 0]]

data Rejects = Rejects {unreadable :: Int, forged :: Int, unknown :: Int}

instance Semigroup Rejects where
  a <> b = Rejects {unreadable = a.unreadable + b.unreadable, forged = a.forged + b.forged, unknown = a.unknown + b.unknown}

data Batch a = Batch {plays :: Vector a, rejects :: Rejects}

data Play = Play
  { id :: Int,
    time :: Int,
    screen :: Text,
    campaign :: Text,
    shownMs :: Int,
    isOk :: Bool,
    signature :: Text
  }

data EnrichedPlay = EnrichedPlay
  { id :: Int,
    time :: Int,
    screen :: Text,
    campaign :: Text,
    advertiser :: Text,
    country :: Text,
    venue :: Text,
    daypart :: Text,
    isQualified :: Bool,
    impressions :: Int,
    revenueCents :: Int
  }

-- | The block's number in the log says which numbers its lines have.
parseBlock :: Int -> Text -> Batch Play
parseBlock block text = Batch {plays, rejects = Rejects {unreadable = V.length rows - V.length plays, forged = 0, unknown = 0}}
  where
    rows = V.fromList (T.split (== '\n') text)
    plays = V.imapMaybe (\n -> parsePlay (block * blockLines + n)) rows

parsePlay :: Int -> Text -> Maybe Play
parsePlay number line = case T.split (== '|') line of
  [timeText, screen, campaign, shownText, status, signature]
    | T.length signature == 8 -> do
        time <- wholeNumber timeText
        shownMs <- wholeNumber shownText
        isOk <- parseStatus status
        Just Play {id = number, time, screen, campaign, shownMs, isOk, signature}
  _ -> Nothing

parseStatus :: Text -> Maybe Bool
parseStatus "ok" = Just True
parseStatus "failed" = Just False
parseStatus _ = Nothing

wholeNumber :: Text -> Maybe Int
wholeNumber text = case decimal text of
  Right (n, "") -> Just n
  _ -> Nothing

data Campaign = Campaign {advertiser :: Text, cpmCents :: Int, minShownMs :: Int}
  deriving stock (Generic)

-- | A screen with its hourly impressions.
data Site = Site {screen :: Screen, hourly :: U.Vector Int}
  deriving stock (Generic)

-- | What plays are looked up in.
data Tables = Tables {sites :: HashMap Text Site, campaigns :: HashMap Text Campaign}
  deriving stock (Generic)

instance NFData Campaign

instance NFData Site

instance NFData Tables

makeTables :: Boxed.Vector Screen -> Tables
makeTables screens =
  Tables
    { sites = HashMap.fromList [(screen.code, Site {screen, hourly = hourlyImpressions screen}) | screen <- toList screens],
      campaigns = HashMap.fromList (evalState (traverse drawCampaign [0 .. campaignCount - 1]) (newRng 2))
    }

drawCampaign :: Int -> State Rng (Text, Campaign)
drawCampaign number = do
  advertiser <- (advertisers !) <$> below (V.length advertisers)
  cpmCents <- (200 +) <$> below 1800
  minShownMs <- (2000 +) <$> below 6000
  pure (campaignName number, Campaign {advertiser, cpmCents, minShownMs})

data Rejection = Forged | Unknown
  deriving stock (Eq)

enrich :: Tables -> Batch Play -> Batch EnrichedPlay
enrich tables batch = Batch {plays, rejects = batch.rejects <> Rejects {unreadable = 0, forged, unknown = V.length rejected - forged}}
  where
    (rejected, plays) = V.partitionWith (enrichPlay tables) batch.plays
    forged = V.length (V.filter (== Forged) rejected)

enrichPlay :: Tables -> Play -> Either Rejection EnrichedPlay
enrichPlay tables play
  | formatSignature (sign play.screen play.campaign play.time play.shownMs) /= play.signature = Left Forged
  | Just site <- HashMap.lookup play.screen tables.sites,
    Just campaign <- HashMap.lookup play.campaign tables.campaigns =
      Right (enrichWith site campaign play)
  | otherwise = Left Unknown

enrichWith :: Site -> Campaign -> Play -> EnrichedPlay
enrichWith site booked Play {id = number, time, screen, campaign, shownMs, isOk} =
  EnrichedPlay
    { id = number,
      time,
      screen,
      campaign,
      advertiser = booked.advertiser,
      country = site.screen.country,
      venue = site.screen.venue,
      daypart = dayparts ! (hour `rem` 24 `quot` 6),
      isQualified,
      impressions,
      revenueCents = if isQualified then impressions * booked.cpmCents `quot` 1000 else 0
    }
  where
    -- 1970 began on a Thursday; the week of the table begins on Monday.
    hour = (time `quot` 3600 + 72) `rem` 168
    impressions = site.hourly U.! hour * shownMs `quot` 60_000
    isQualified = isOk && shownMs >= booked.minShownMs

data PlaceTotals = PlaceTotals {plays :: Int, qualified :: Int, impressions :: Int, revenueCents :: Int}

instance Semigroup PlaceTotals where
  a <> b =
    PlaceTotals
      { plays = a.plays + b.plays,
        qualified = a.qualified + b.qualified,
        impressions = a.impressions + b.impressions,
        revenueCents = a.revenueCents + b.revenueCents
      }

data LastPlay = LastPlay {time :: Int, id :: Int, screen :: Text}

data CampaignTotals = CampaignTotals {advertiser :: Text, plays :: Int, revenueCents :: Int, screens :: HashSet Text, lastPlay :: LastPlay}

data Totals = Totals {rejects :: Rejects, places :: HashMap Text PlaceTotals, campaigns :: HashMap Text CampaignTotals}

emptyTotals :: Totals
emptyTotals = Totals {rejects = Rejects {unreadable = 0, forged = 0, unknown = 0}, places = HashMap.empty, campaigns = HashMap.empty}

addBatch :: Totals -> Batch EnrichedPlay -> Totals
addBatch totals batch =
  Totals
    { rejects = totals.rejects <> batch.rejects,
      places = V.foldl' addToPlace totals.places batch.plays,
      campaigns = V.foldl' addToCampaign totals.campaigns batch.plays
    }

addToPlace :: HashMap Text PlaceTotals -> EnrichedPlay -> HashMap Text PlaceTotals
addToPlace places play = HashMap.insertWith (<>) (T.intercalate "/" [play.country, play.venue, play.daypart]) one places
  where
    one = PlaceTotals {plays = 1, qualified = fromEnum play.isQualified, impressions = play.impressions, revenueCents = play.revenueCents}

addToCampaign :: HashMap Text CampaignTotals -> EnrichedPlay -> HashMap Text CampaignTotals
addToCampaign campaigns play = HashMap.alter (Just . addPlay . fromMaybe none) play.campaign campaigns
  where
    none = CampaignTotals {advertiser = "", plays = 0, revenueCents = 0, screens = HashSet.empty, lastPlay = LastPlay {time = 0, id = 0, screen = ""}}
    addPlay sums =
      CampaignTotals
        { advertiser = play.advertiser,
          plays = sums.plays + 1,
          revenueCents = sums.revenueCents + play.revenueCents,
          screens = HashSet.insert play.screen sums.screens,
          lastPlay =
            if (play.time, play.id) > (sums.lastPlay.time, sums.lastPlay.id)
              then LastPlay {time = play.time, id = play.id, screen = play.screen}
              else sums.lastPlay
        }
