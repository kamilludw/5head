module Main (main) where

import Control.DeepSeq (NFData)
import Control.Monad (filterM, replicateM)
import Control.Monad.ST (ST, runST)
import Control.Monad.State.Strict (State, StateT, evalState, evalStateT, lift)
import Data.Bits (testBit)
import Data.Foldable (toList)
import Data.HashMap.Strict (HashMap)
import Data.HashMap.Strict qualified as HashMap
import Data.IntMap.Strict (IntMap)
import Data.IntMap.Strict qualified as IntMap
import Data.IntSet (IntSet)
import Data.IntSet qualified as IntSet
import Data.List (sortOn)
import Data.Ord (Down (..))
import Data.Text (Text)
import Data.Vector (Vector, (!))
import Data.Vector qualified as V
import Data.Vector.Strict.Mutable qualified as VM
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable (MVector)
import Data.Vector.Unboxed.Mutable qualified as M
import GHC.Generics (Generic)
import Lib
import Lib.Pool

requestsPerDay, secondsPerDay, pacingInterval, fullRate :: Int
requestsPerDay = 60_000
secondsPerDay = 86_400
pacingInterval = 900
-- A pacing rate is out of this many.
fullRate = 1000

-- | A screen with what to expect in each hour of the week.
data Site = Site {screen :: Screen, hourly :: U.Vector Int}
  deriving stock (Generic)

instance NFData Site

data Request = Request {hour :: Int, screen :: Screen, audience :: Int}

-- --- Campaigns

data Rule
  = AllOf [Rule]
  | AnyOf [Rule]
  | Not Rule
  | HasTag Text
  | -- | The end is exclusive; the span may run past midnight.
    Hours Int Int
  | Portrait
  | MinAudience Int
  deriving stock (Generic)

instance NFData Rule

matches :: Request -> Rule -> Bool
matches request = \case
  AllOf rules -> all (matches request) rules
  AnyOf rules -> any (matches request) rules
  Not rule -> not (matches request rule)
  HasTag tag -> tag `elem` request.screen.tags
  Hours from to
    | from < to -> request.hour >= from && request.hour < to
    | otherwise -> request.hour >= from || request.hour < to
  Portrait -> request.screen.height > request.screen.width
  MinAudience audience -> request.audience >= audience

drawTag :: State Rng Rule
drawTag = HasTag . (allTags !) <$> below 32

drawRule :: State Rng Rule
drawRule =
  AllOf . concat
    <$> sequence
      [ oneIn 2 $ do
          from <- below 24
          (\hours -> Hours from ((from + 6 + hours) `rem` 24)) <$> below 12,
        oneIn 3 $ do
          count <- (4 +) <$> below 8
          AnyOf <$> replicateM count drawTag,
        oneIn 3 (Not <$> drawTag),
        oneIn 4 (pure Portrait),
        oneIn 3 (MinAudience <$> below 12)
      ]
  where
    oneIn n part = do
      isWanted <- (== 0) <$> below n
      if isWanted then (: []) <$> part else pure []

data Campaign = Campaign
  { id :: Int,
    advertiser :: Int,
    category :: Int,
    bidCents :: Int,
    -- | Percent added to the bid in peak hours.
    peakBoost :: Int,
    budget :: Int,
    -- | Plays a day.
    capPerScreen :: Int,
    -- | Bit @d@ is set if the campaign runs on weekday @d@.
    weekdays :: Int,
    countries :: [Text],
    venues :: [Text],
    rule :: Rule
  }
  deriving stock (Generic)

instance NFData Campaign

drawCampaign :: Int -> State Rng Campaign
drawCampaign number = do
  advertiser <- (1 +) <$> below 120
  bidCents <- (200 +) <$> below 2300
  peakBoost <- below 50
  budget <- (\n -> (20 + n) * 50_000) <$> below 200
  capPerScreen <- (1 +) <$> below 6
  weekdays <- (1 +) <$> below 127
  targetCountries <- filterM (const ((== 0) <$> below 4)) (toList countries)
  targetVenues <- filterM (const ((== 0) <$> below 3)) (toList venues)
  rule <- drawRule
  pure
    Campaign
      { id = number,
        advertiser,
        category = advertiser `rem` 24,
        bidCents,
        peakBoost,
        budget,
        capPerScreen,
        weekdays,
        countries = targetCountries,
        venues = targetVenues,
        rule
      }

bidAt :: Int -> Campaign -> Int
bidAt hour campaign
  | isPeak = campaign.bidCents * (100 + campaign.peakBoost) `quot` 100
  | otherwise = campaign.bidCents
  where
    isPeak = hour == 7 || hour == 8 || (hour >= 16 && hour <= 18)

-- | By country, then venue, the positions of the campaigns that target them.
type TargetingIndex = HashMap Text (HashMap Text (U.Vector Int))

makeIndex :: Vector Campaign -> Int -> TargetingIndex
makeIndex campaigns weekday = HashMap.map (HashMap.map U.fromList) (V.ifoldr' addCampaign HashMap.empty campaigns)
  where
    addCampaign position campaign byCountry
      | testBit campaign.weekdays weekday = foldl' (addCountry position campaign.venues) byCountry campaign.countries
      | otherwise = byCountry
    addCountry position targeted byCountry country =
      HashMap.insert country (foldl' (addVenue position) (venuesIn country byCountry) targeted) byCountry
    addVenue position byVenue venue = HashMap.insertWith (++) venue [position] byVenue

venuesIn :: Text -> HashMap Text (HashMap Text a) -> HashMap Text a
venuesIn = HashMap.lookupDefault HashMap.empty

findCampaigns :: TargetingIndex -> Screen -> U.Vector Int
findCampaigns index screen = HashMap.lookupDefault U.empty screen.venue (venuesIn screen.country index)

-- --- Serving

data Rejection = Blocked | Targeting | Floor | Budget | Pacing | Frequency | Separation
  deriving stock (Bounded, Enum)

rejectionCount :: Int
rejectionCount = fromEnum (maxBound :: Rejection) + 1

-- | What has played on one screen today; the last three plays, the latest first.
data ScreenHistory = ScreenHistory {playsByCampaign :: IntMap Int, recent :: [Campaign]}

playsOf :: Campaign -> ScreenHistory -> Int
playsOf campaign history = IntMap.findWithDefault 0 campaign.id history.playsByCampaign

isSeparate :: Campaign -> ScreenHistory -> Bool
isSeparate campaign history = case history.recent of
  [] -> True
  latest : earlier -> latest.category /= campaign.category && all isNoCompetitor earlier
  where
    isNoCompetitor played = played.category /= campaign.category || played.advertiser == campaign.advertiser

recordPlay :: Campaign -> ScreenHistory -> ScreenHistory
recordPlay campaign ScreenHistory {playsByCampaign, recent} =
  ScreenHistory {playsByCampaign = IntMap.insertWith (+) campaign.id 1 playsByCampaign, recent = latest}
  where
    latest = case recent of
      [one, two, _] -> [campaign, one, two]
      _ -> campaign : recent

data Play = Play {hour :: Int, screen :: Screen, campaign :: Campaign, audience :: Int, cost :: Int}

-- | The state of the day. The first five vectors have an item per campaign.
data AdServer s = AdServer
  { campaigns :: Vector Campaign,
    index :: TargetingIndex,
    rates :: MVector s Int,
    plays :: MVector s Int,
    audiences :: MVector s Int,
    spent :: MVector s Int,
    -- | One row of reasons per campaign.
    rejections :: MVector s Int,
    histories :: VM.MVector s ScreenHistory
  }

newAdServer :: Vector Campaign -> Int -> Int -> ST s (AdServer s)
newAdServer campaigns screens weekday =
  AdServer campaigns (makeIndex campaigns weekday)
    <$> M.replicate count fullRate
    <*> M.replicate count 0
    <*> M.replicate count 0
    <*> M.replicate count 0
    <*> M.replicate (count * rejectionCount) 0
    <*> VM.replicate screens ScreenHistory {playsByCampaign = IntMap.empty, recent = []}
  where
    count = V.length campaigns

-- | Holds back campaigns that spend faster than the day passes. Returns when the next review is due.
reviewUntil :: AdServer s -> Int -> Int -> ST s Int
reviewUntil server second due
  | second < due = pure due
  | otherwise = do
      V.imapM_ review server.campaigns
      reviewUntil server second (due + pacingInterval)
  where
    review position campaign = do
      spent <- M.read server.spent position
      let isAhead = spent * secondsPerDay > campaign.budget * due
          slower rate = max 10 (rate * 8 `quot` 10)
          faster rate = min fullRate (rate * 11 `quot` 10 + 1)
      M.modify server.rates (if isAhead then slower else faster) position

-- | The random numbers are the pacer's.
findRejection :: AdServer s -> Request -> ScreenHistory -> Int -> Int -> StateT Rng (ST s) (Maybe Rejection)
findRejection server request history position bidCents
  | testBit request.screen.blockedCategories campaign.category = pure (Just Blocked)
  | not (matches request campaign.rule) = pure (Just Targeting)
  | bidCents < request.screen.floorCents = pure (Just Floor)
  | otherwise = do
      spent <- lift (M.read server.spent position)
      if spent + bidCents * request.audience > campaign.budget then pure (Just Budget) else pace
  where
    campaign = server.campaigns ! position
    pace = do
      drawn <- below fullRate
      rate <- lift (M.read server.rates position)
      pure (if drawn < rate then checkHistory else Just Pacing)
    checkHistory
      | playsOf campaign history >= campaign.capPerScreen = Just Frequency
      | not (isSeparate campaign history) = Just Separation
      | otherwise = Nothing

data Bid = Bid {position :: Int, cents :: Int}

data Standing = Standing {leader :: Bid, runnerUpCents :: Int}

-- | The position of the winner and the CPM it pays, or nothing without bids.
runAuction :: Int -> [Bid] -> Maybe (Int, Int)
runAuction _ [] = Nothing
runAuction floorCents (first : others) = Just (leader.position, min leader.cents (max floorCents (runnerUpCents + 1)))
  where
    Standing {leader, runnerUpCents} = foldl' challenge Standing {leader = first, runnerUpCents = 0} others
    -- Bids come in id order, so the lower id keeps a tie.
    challenge standing bid
      | bid.cents <= standing.leader.cents =
          Standing {leader = standing.leader, runnerUpCents = max standing.runnerUpCents bid.cents}
      | otherwise = Standing {leader = bid, runnerUpCents = standing.leader.cents}

-- | Sells one slot.
serve :: AdServer s -> Request -> StateT Rng (ST s) (Maybe Play)
serve server request = do
  history <- lift (VM.read server.histories place)
  let collect bids position = do
        let cents = bidAt request.hour (server.campaigns ! position)
        rejection <- findRejection server request history position cents
        case rejection of
          Nothing -> pure (Bid {position, cents} : bids)
          Just reason -> bids <$ lift (M.modify server.rejections (+ 1) (position * rejectionCount + fromEnum reason))
  bids <- U.foldM' collect [] (findCampaigns server.index request.screen)
  case runAuction request.screen.floorCents (reverse bids) of
    Nothing -> pure Nothing
    Just (winner, price) -> lift $ do
      let campaign = server.campaigns ! winner
          cost = price * request.audience
          !play = Play {hour = request.hour, screen = request.screen, campaign, audience = request.audience, cost}
      M.modify server.plays (+ 1) winner
      M.modify server.audiences (+ request.audience) winner
      M.modify server.spent (+ cost) winner
      VM.write server.histories place (recordPlay campaign history)
      pure (Just play)
  where
    place = request.screen.id - 1

-- --- The report

data CountryLine = CountryLine {plays :: Int, audience :: Int, spent :: Int}

instance Semigroup CountryLine where
  a <> b = CountryLine {plays = a.plays + b.plays, audience = a.audience + b.audience, spent = a.spent + b.spent}

data AdvertiserLine = AdvertiserLine {plays :: Int, spent :: Int, screens :: IntSet}

instance Semigroup AdvertiserLine where
  a <> b = AdvertiserLine {plays = a.plays + b.plays, spent = a.spent + b.spent, screens = a.screens <> b.screens}

-- | One campaign's day.
data Flight = Flight {campaign :: Campaign, plays :: Int, audience :: Int, spent :: Int, rejections :: U.Vector Int}

data Report = Report
  { closed :: Int,
    -- | To open screens, by hour.
    requests :: U.Vector Int,
    sold :: [Play],
    flights :: [Flight]
  }

flightsOf :: AdServer s -> ST s [Flight]
flightsOf server = do
  plays <- U.freeze server.plays
  audiences <- U.freeze server.audiences
  spent <- U.freeze server.spent
  rejections <- U.freeze server.rejections
  let toFlight position campaign =
        Flight
          { campaign,
            plays = plays U.! position,
            audience = audiences U.! position,
            spent = spent U.! position,
            rejections = U.slice (position * rejectionCount) rejectionCount rejections
          }
  pure (toList (V.imap toFlight server.campaigns))

-- | What the requests so far have led to. The latest play comes first.
data Progress = Progress {closed :: Int, sold :: [Play], nextReview :: Int}

simulateDay :: Vector Site -> Vector Campaign -> Int -> Report
simulateDay sites campaigns day = runST $ do
  server <- newAdServer campaigns (V.length sites) weekday
  requests <- M.replicate 24 0
  let handle Progress {closed, sold, nextReview} n pick
        | hour < screen.openHour || hour >= screen.closeHour = pure Progress {closed = closed + 1, sold, nextReview}
        | otherwise = do
            lift (M.modify requests (+ 1) hour)
            due <- lift (reviewUntil server second nextReview)
            play <- serve server Request {hour, screen, audience = 1 + hourly U.! (weekday * 24 + hour) `quot` 60}
            pure Progress {closed, sold = maybe sold (: sold) play, nextReview = due}
        where
          second = n * secondsPerDay `quot` requestsPerDay
          hour = second `quot` 3600
          Site {screen, hourly} = sites ! pick
      start = Progress {closed = 0, sold = [], nextReview = pacingInterval}
  end <- evalStateT (U.ifoldM' handle start picks) (newRng (fromIntegral (day + 1000)))
  Report end.closed <$> U.freeze requests <*> pure end.sold <*> flightsOf server
  where
    weekday = day `rem` 7
    picks = evalState (U.replicateM requestsPerDay (below (V.length sites))) (newRng (fromIntegral day))

ratio :: Int -> Int -> Double
ratio _ 0 = 0
ratio part whole = fromIntegral part / fromIntegral whole

hashReport :: Report -> Hash
hashReport Report {closed, requests, sold, flights} = foldl' hashCampaign advertisersHash sortedFlights
  where
    unsold = requestsPerDay - closed - length sold
    playsByHour = U.accumulate (+) (U.replicate 24 0) (U.fromList [(play.hour, 1) | play <- sold])
    hoursHash = U.foldl' hashHour (newHash `addInt` closed `addInt` unsold) (U.zip requests playsByHour)
    hashHour hash (asked, plays) = hash `addInt` asked `addInt` plays `addFloat` ratio plays asked

    countryLines = sortOn fst (HashMap.toList (foldl' addToCountry HashMap.empty sold))
    addToCountry byCountry play = HashMap.insertWith (<>) play.screen.country line byCountry
      where
        line = CountryLine {plays = 1, audience = play.audience, spent = play.cost}
    countriesHash = foldl' hashCountry hoursHash countryLines
    hashCountry hash (country, line) = foldl' addInt (addString hash country) [line.plays, line.audience, line.spent]

    advertiserLines = sortOn (\(advertiser, line) -> (Down line.spent, advertiser)) (IntMap.toList byAdvertiser)
    byAdvertiser = foldl' addToAdvertiser IntMap.empty sold
    addToAdvertiser sums play = IntMap.insertWith (<>) play.campaign.advertiser line sums
      where
        line = AdvertiserLine {plays = 1, spent = play.cost, screens = IntSet.singleton play.screen.id}
    advertisersHash = foldl' hashAdvertiser countriesHash advertiserLines
    hashAdvertiser hash (advertiser, line) =
      foldl' addInt hash [advertiser, line.plays, line.spent, IntSet.size line.screens]

    sortedFlights = sortOn (\flight -> (Down flight.spent, flight.campaign.id)) flights
    hashCampaign hash flight = U.foldl' addInt (foldl' addFloat counted ratios) flight.rejections
      where
        counted = foldl' addInt hash [flight.campaign.id, flight.plays, flight.audience, flight.spent]
        ratios = [ratio flight.spent flight.campaign.budget, ratio flight.spent flight.audience]

main :: IO ()
main = do
  sites <- prepared (V.map (\screen -> Site {screen, hourly = hourlyImpressions screen}) (makePool 2_000 5))
  campaigns <- prepared (V.fromList (evalState (mapM drawCampaign [1 .. 500]) (newRng 5)))
  run $ \i -> do
    (everySite, everyone) <- opaque (sites, campaigns)
    pure (hashValue (hashReport (simulateDay everySite everyone i)))
