module Main (main) where

import Control.Monad (foldM, replicateM)
import Control.Monad.State.Strict (State, evalState)
import Data.IORef (newIORef, readIORef, writeIORef)
import Data.IntMap.Strict (IntMap, (!))
import Data.IntMap.Strict qualified as IntMap
import Data.Maybe (fromMaybe, isJust)
import Data.Ord (Down (..), comparing)
import Data.Sequence (Seq (..), (|>))
import Data.Sequence qualified as Seq
import Data.Text (Text)
import Data.Text qualified as T
import Data.Vector qualified as V
import Data.Vector.Algorithms.Intro qualified as Intro
import Lib
import Prelude hiding (log)

setupEvents, snapshotEvery, newEvents, replays, topAccounts, samples :: Int
setupEvents = 400_000
snapshotEvery = 40_000
newEvents = 2000
replays = 30
topAccounts = 5
samples = 100

data Event
  = AccountOpened {account :: Int, name :: Text, credit :: Int}
  | CampaignCreated {campaign :: Int, account :: Int, name :: Text, budget :: Int}
  | Deposited {account :: Int, cents :: Int}
  | Paused {campaign :: Int}
  | Resumed {campaign :: Int}
  | BudgetMoved {from :: Int, to :: Int, cents :: Int}
  | Refunded {campaign :: Int, cents :: Int}
  | Played {campaign :: Int, screen :: Int, cents :: Int, impressions :: Int}

-- | The time is in seconds.
data LogEntry = LogEntry {at :: Int, event :: Event}

data Account = Account
  { id :: Int,
    name :: Text,
    creditCents :: Int,
    balanceCents :: Int,
    spentCents :: Int,
    campaignIds :: Seq Int
  }

data Campaign = Campaign
  { id :: Int,
    account :: Int,
    name :: Text,
    budgetCents :: Int,
    -- | What it has spent of its budget.
    usedCents :: Int,
    impressions :: Int,
    plays :: Int,
    refused :: Int,
    lastPlayAt :: Int,
    lastScreen :: Int,
    pausedAt :: Maybe Int,
    pausedSeconds :: Int
  }

-- | What the events so far amount to.
data Ledger = Ledger {accounts :: IntMap Account, campaigns :: IntMap Campaign, ignored :: Int}

emptyLedger :: Ledger
emptyLedger = Ledger {accounts = IntMap.empty, campaigns = IntMap.empty, ignored = 0}

-- | Ids count up from 1 and nothing is ever removed. 'IntMap.size' would count them one by one.
highestId :: IntMap a -> Int
highestId = maybe 0 fst . IntMap.lookupMax

changeAccount :: Int -> (Account -> Account) -> Ledger -> Ledger
changeAccount number change ledger = ledger {accounts = IntMap.adjust change number ledger.accounts}

changeCampaign :: Int -> (Campaign -> Campaign) -> Ledger -> Ledger
changeCampaign number change ledger = ledger {campaigns = IntMap.adjust change number ledger.campaigns}

apply :: Ledger -> LogEntry -> Ledger
apply ledger LogEntry {at, event} = case event of
  AccountOpened {account, name, credit} ->
    ledger {accounts = IntMap.insert account (openedAccount account name credit) ledger.accounts}
  CampaignCreated {campaign, account, name, budget} ->
    changeAccount account (\a -> a {campaignIds = a.campaignIds |> campaign}) $
      ledger {campaigns = IntMap.insert campaign (createdCampaign campaign account name budget) ledger.campaigns}
  Deposited {account, cents} -> changeAccount account (\a -> a {balanceCents = a.balanceCents + cents}) ledger
  Paused {campaign} -> case (ledger.campaigns ! campaign).pausedAt of
    Just _ -> ignoring
    Nothing -> changeCampaign campaign (\c -> c {pausedAt = Just at}) ledger
  Resumed {campaign} -> case (ledger.campaigns ! campaign).pausedAt of
    Just since -> changeCampaign campaign (\c -> c {pausedAt = Nothing, pausedSeconds = c.pausedSeconds + at - since}) ledger
    Nothing -> ignoring
  BudgetMoved {from, to, cents} ->
    let giver = ledger.campaigns ! from
        moved = min cents (giver.budgetCents - giver.usedCents)
        addBudget more c = c {budgetCents = c.budgetCents + more}
     in changeCampaign to (addBudget moved) (changeCampaign from (addBudget (-moved)) ledger)
  Refunded {campaign, cents} ->
    let payer = ledger.campaigns ! campaign
        refund = min cents payer.usedCents
     in changeAccount payer.account (\a -> a {spentCents = a.spentCents - refund, balanceCents = a.balanceCents + refund}) $
          changeCampaign campaign (\c -> c {usedCents = c.usedCents - refund}) ledger
  Played {campaign, screen, cents, impressions} -> play ledger at campaign screen cents impressions
  where
    ignoring = ledger {ignored = ledger.ignored + 1}

openedAccount :: Int -> Text -> Int -> Account
openedAccount number name creditCents =
  Account {id = number, name, creditCents, balanceCents = 0, spentCents = 0, campaignIds = Seq.empty}

createdCampaign :: Int -> Int -> Text -> Int -> Campaign
createdCampaign number account name budgetCents =
  Campaign
    { id = number,
      account,
      name,
      budgetCents,
      usedCents = 0,
      impressions = 0,
      plays = 0,
      refused = 0,
      lastPlayAt = 0,
      lastScreen = 0,
      pausedAt = Nothing,
      pausedSeconds = 0
    }

play :: Ledger -> Int -> Int -> Int -> Int -> Int -> Ledger
play ledger at number screen cents impressions
  | isJust campaign.pausedAt || isOverBudget || account.balanceCents - cents < -account.creditCents =
      changeCampaign number (\c -> c {refused = c.refused + 1}) ledger
  | otherwise =
      ledger
        { campaigns = IntMap.insert number charged ledger.campaigns,
          accounts = IntMap.insert campaign.account account {spentCents = account.spentCents + cents, balanceCents = account.balanceCents - cents} ledger.accounts
        }
  where
    campaign = ledger.campaigns ! number
    account = ledger.accounts ! campaign.account
    isOverBudget = campaign.usedCents + cents > campaign.budgetCents
    charged =
      campaign
        { usedCents = campaign.usedCents + cents,
          impressions = campaign.impressions + impressions,
          plays = campaign.plays + 1,
          lastPlayAt = at,
          lastScreen = screen
        }

data EventStore = EventStore
  { live :: Ledger,
    log :: Seq LogEntry,
    -- | By the number of events before each.
    snapshots :: IntMap Ledger
  }

emptyStore :: EventStore
emptyStore = EventStore {live = emptyLedger, log = Seq.empty, snapshots = IntMap.singleton 0 emptyLedger}

lastAt :: EventStore -> Int
lastAt store = case store.log of
  _ :|> entry -> entry.at
  Empty -> 0

append :: EventStore -> LogEntry -> EventStore
append store !entry = EventStore {live, log = store.log |> entry, snapshots}
  where
    live = apply store.live entry
    size = Seq.length store.log + 1
    snapshots
      | size `rem` snapshotEvery == 0 = IntMap.insert size live store.snapshots
      | otherwise = store.snapshots

appendNext :: (Ledger -> State Rng Event) -> EventStore -> State Rng EventStore
appendNext draw store = do
  pause <- (1 +) <$> below 20
  event <- draw store.live
  pure $! append store LogEntry {at = lastAt store + pause, event}

-- | The number of events until that time, by binary search.
eventsUntil :: Int -> Seq LogEntry -> Int
eventsUntil time entries = go 0 (Seq.length entries)
  where
    go !low !high
      | low == high = low
      | (Seq.index entries middle).at <= time = go (middle + 1) high
      | otherwise = go low middle
      where
        middle = (low + high) `quot` 2

ledgerAt :: EventStore -> Int -> Ledger
ledgerAt store time = foldl' apply ledger (Seq.drop events (Seq.take end store.log))
  where
    end = eventsUntil time store.log
    (events, ledger) = fromMaybe (0, emptyLedger) (IntMap.lookupLE end store.snapshots)

openAccount, createCampaign, drawEvent :: Ledger -> State Rng Event
openAccount ledger = (\credit -> AccountOpened {account, name = "account " <> T.show account, credit}) <$> below 50_000
  where
    account = highestId ledger.accounts + 1
createCampaign ledger = do
  account <- drawId ledger.accounts
  budget <- (2000 +) <$> below 10_000
  pure CampaignCreated {campaign, account, name = "campaign " <> T.show campaign, budget}
  where
    campaign = highestId ledger.campaigns + 1
drawEvent ledger = below 1000 >>= draw
  where
    draw :: Int -> State Rng Event
    draw k
      | k < 5 = openAccount ledger
      | k < 30 = createCampaign ledger
      | k < 70 = Deposited <$> drawId ledger.accounts <*> ((1000 +) <$> below 6000)
      | k < 80 = Paused <$> drawId ledger.campaigns
      | k < 100 = Resumed <$> drawId ledger.campaigns
      | k < 120 = do
          from <- drawId ledger.campaigns
          let siblings = (ledger.accounts ! (ledger.campaigns ! from).account).campaignIds
          to <- Seq.index siblings <$> below (Seq.length siblings)
          BudgetMoved from to . (1 +) <$> below 3000
      | k < 140 = Refunded <$> drawId ledger.campaigns <*> ((1 +) <$> below 500)
      | otherwise = Played <$> drawId ledger.campaigns <*> ((1 +) <$> below 100_000) <*> ((1 +) <$> below 300) <*> ((1 +) <$> below 200)

drawId :: IntMap a -> State Rng Int
drawId known = (1 +) <$> below (highestId known)

data AccountSums = AccountSums {balance :: Int, spent :: Int}

data CampaignSums = CampaignSums {budget :: Int, impressions :: Int, plays :: Int, refusals :: Int, pausedSeconds :: Int}

sumAccounts :: IntMap Account -> AccountSums
sumAccounts = IntMap.foldl' (\sums a -> AccountSums {balance = sums.balance + a.balanceCents, spent = sums.spent + a.spentCents}) (AccountSums 0 0)

sumCampaigns :: IntMap Campaign -> CampaignSums
sumCampaigns = IntMap.foldl' addCampaign (CampaignSums 0 0 0 0 0)
  where
    addCampaign sums c =
      CampaignSums
        { budget = sums.budget + c.budgetCents,
          impressions = sums.impressions + c.impressions,
          plays = sums.plays + c.plays,
          refusals = sums.refusals + c.refused,
          pausedSeconds = sums.pausedSeconds + c.pausedSeconds
        }

hashLedger :: Hash -> Ledger -> State Rng Hash
hashLedger hash Ledger {accounts, campaigns, ignored}
  | IntMap.null campaigns = pure $! topped
  | otherwise = do
      sampled <- replicateM samples (drawId campaigns)
      pure $! foldl' hashCampaign topped (map (campaigns !) sampled)
  where
    ofAccounts = sumAccounts accounts
    ofCampaigns = sumCampaigns campaigns
    counts = [highestId accounts, highestId campaigns, ignored, ofAccounts.balance, ofAccounts.spent]
    sums = [ofCampaigns.budget, ofCampaigns.impressions, ofCampaigns.plays, ofCampaigns.refusals, ofCampaigns.pausedSeconds]
    ranked = V.modify (Intro.sortBy (comparing (\a -> (Down a.spentCents, a.id)))) (V.fromList (IntMap.elems accounts))
    topped = V.foldl' hashAccount (foldl' addInt hash (counts ++ sums)) (V.take topAccounts ranked)
    hashAccount h a = h `addInt` a.id `addString` a.name `addInt` a.spentCents `addInt` Seq.length a.campaignIds

hashCampaign :: Hash -> Campaign -> Hash
hashCampaign hash c = foldl' addInt (hash `addInt` c.id `addInt` c.account `addString` c.name) numbers
  where
    numbers = [c.budgetCents, c.usedCents, c.impressions, c.plays, c.refused, c.lastPlayAt, c.lastScreen, fromMaybe 0 c.pausedAt, c.pausedSeconds]

setUp :: State Rng EventStore
setUp = do
  opened <- appendNext openAccount emptyStore
  created <- appendNext createCampaign opened
  foldM (\store _ -> appendNext drawEvent store) created [3 .. setupEvents]

-- | Goes back to the ledger at a random time.
replay :: EventStore -> Hash -> Int -> State Rng Hash
replay store hash _ = below (lastAt store + 1) >>= hashLedger hash . ledgerAt store

iteration :: EventStore -> State Rng (EventStore, Hash)
iteration before = do
  store <- foldM (\store _ -> appendNext drawEvent store) before [1 .. newEvents]
  hash <- foldM (replay store) newHash [1 .. replays]
  pure (store, hash)

main :: IO ()
main = do
  current <- newIORef $! evalState setUp (newRng 1)
  run $ \i -> do
    (store, hash) <- (\before -> evalState (iteration before) (newRng (fromIntegral i + 10))) <$> readIORef current
    writeIORef current $! store
    pure (hashValue hash)
