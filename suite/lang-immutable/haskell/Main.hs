module Main (main) where

import Control.DeepSeq (NFData)
import Control.Monad (foldM, guard)
import Control.Monad.State.Strict (State, StateT, evalState, evalStateT, get, lift, modify', runState)
import Data.Sequence (Seq (..), (|>))
import Data.Sequence qualified as Seq
import Data.Text (Text)
import Data.Text qualified as T
import Data.Vector.Strict (Vector, (!), (//))
import Data.Vector.Strict qualified as V
import Data.Word (Word32)
import GHC.Generics (Generic)
import GHC.Records (HasField)
import Lib

campaignCount, steps, stepsPerHash, undoLimit :: Int
campaignCount = 200
steps = 40_000
stepsPerHash = 2000
undoLimit = 50

data Creative = Creative {id :: Int, weight :: Int, approved :: Bool}
  deriving stock (Generic)

data LineItem = LineItem {id :: Int, bidCents :: Int, impressions :: Int, creatives :: Vector Creative}
  deriving stock (Generic)

data Campaign = Campaign {id :: Int, name :: Text, budgetCents :: Int, paused :: Bool, lineItems :: Vector LineItem}
  deriving stock (Generic)

data Snapshot = Snapshot {revision :: Int, campaigns :: Vector Campaign}
  deriving stock (Generic)

instance NFData Creative

instance NFData LineItem

instance NFData Campaign

instance NFData Snapshot

-- | The ids of a campaign and of a line item in it.
data LineItemPath = LineItemPath Int Int

data CreativePath = CreativePath LineItemPath Int

data Action
  = RenameCampaign Int Text
  | SetBudget Int Int
  | SetPaused Int Bool
  | AddLineItem Int LineItem
  | RemoveLineItem LineItemPath
  | SetBid LineItemPath Int
  | Deliver LineItemPath Int
  | AddCreative LineItemPath Creative
  | RemoveCreative CreativePath
  | SetWeight CreativePath Int
  | Approve CreativePath

-- From here to 'reduce', 'Nothing' stands for no effect.

updateById :: (HasField "id" item Int) => Int -> (item -> Maybe item) -> Vector item -> Maybe (Vector item)
updateById wanted update items = do
  at <- V.findIndex (\item -> item.id == wanted) items
  next <- update (items ! at)
  pure $! items // [(at, next)]

removeById :: (HasField "id" item Int) => Int -> Vector item -> Maybe (Vector item)
removeById unwanted items = do
  guard (V.length items > 1)
  pure $! V.filter (\item -> item.id /= unwanted) items

updateCampaign :: Int -> (Campaign -> Maybe Campaign) -> Snapshot -> Maybe Snapshot
updateCampaign wanted update before = do
  campaigns <- updateById wanted update before.campaigns
  pure Snapshot {revision = before.revision + 1, campaigns}

updateLineItem :: LineItemPath -> (LineItem -> Maybe LineItem) -> Snapshot -> Maybe Snapshot
updateLineItem (LineItemPath inCampaign wanted) update = updateCampaign inCampaign $ \campaign -> do
  lineItems <- updateById wanted update campaign.lineItems
  pure campaign {lineItems}

updateCreative :: CreativePath -> (Creative -> Maybe Creative) -> Snapshot -> Maybe Snapshot
updateCreative (CreativePath inLineItem wanted) update = updateLineItem inLineItem $ \lineItem -> do
  creatives <- updateById wanted update lineItem.creatives
  pure lineItem {creatives}

reduce :: Action -> Snapshot -> Maybe Snapshot
reduce = \case
  RenameCampaign at name -> updateCampaign at $ \campaign -> Just campaign {name}
  SetBudget at budgetCents -> updateCampaign at $ \campaign -> Just campaign {budgetCents}
  SetPaused at paused -> updateCampaign at $ \campaign -> campaign {paused} <$ guard (campaign.paused /= paused)
  AddLineItem at lineItem -> updateCampaign at $ \campaign ->
    Just campaign {lineItems = V.snoc campaign.lineItems lineItem}
  RemoveLineItem (LineItemPath at unwanted) -> updateCampaign at $ \campaign -> do
    lineItems <- removeById unwanted campaign.lineItems
    pure campaign {lineItems}
  SetBid at bidCents -> updateLineItem at $ \lineItem -> Just lineItem {bidCents}
  Deliver at more -> updateLineItem at $ \lineItem -> Just lineItem {impressions = lineItem.impressions + more}
  AddCreative at creative -> updateLineItem at $ \lineItem ->
    Just lineItem {creatives = V.snoc lineItem.creatives creative}
  RemoveCreative (CreativePath at unwanted) -> updateLineItem at $ \lineItem -> do
    creatives <- removeById unwanted lineItem.creatives
    pure lineItem {creatives}
  SetWeight at weight -> updateCreative at $ \creative -> Just creative {weight}
  Approve at -> updateCreative at $ \creative -> creative {approved = True} <$ guard (not creative.approved)

data History = History
  { -- | The oldest first.
    past :: Seq Snapshot,
    present :: Snapshot,
    -- | The next to redo first.
    future :: [Snapshot]
  }

dispatch :: Action -> History -> History
dispatch action history = case reduce action history.present of
  Nothing -> history
  Just present -> History {past = Seq.drop (Seq.length longer - undoLimit) longer, present, future = []}
  where
    longer = history.past |> history.present

undo :: History -> History
undo history = case history.past of
  Empty -> history
  past :|> present -> History {past, present, future = history.present : history.future}

redo :: History -> History
redo history = case history.future of
  [] -> history
  present : future -> History {past = history.past |> history.present, present, future}

times :: Int -> (a -> a) -> a -> a
times count change start = foldl' (\value _ -> change value) start [1 .. count]

-- | Random numbers, and the last id given out.
type Draw = StateT Rng (State Int)

newId :: Draw Int
newId = lift (modify' (+ 1) >> get)

drawFirst :: Draw Snapshot
drawFirst = Snapshot 0 <$> V.replicateM campaignCount drawCampaign
  where
    drawCampaign = do
      number <- newId
      budgetCents <- drawBudget
      count <- (4 +) <$> below 9
      lineItems <- V.replicateM count (drawLineItem ((1 +) <$> below 6) ((== 1) <$> below 2))
      pure Campaign {id = number, name = "Campaign " <> T.show number, budgetCents, paused = False, lineItems}

drawBudget, drawBid :: Draw Int
drawBudget = (\n -> 1000 * (1 + n)) <$> below 500
drawBid = (100 +) <$> below 900

drawLineItem :: Draw Int -> Draw Bool -> Draw LineItem
drawLineItem drawCount drawApproved = do
  number <- newId
  bidCents <- drawBid
  count <- drawCount
  creatives <- V.replicateM count (drawCreative drawApproved)
  pure LineItem {id = number, bidCents, impressions = 0, creatives}

drawCreative :: Draw Bool -> Draw Creative
drawCreative drawApproved = Creative <$> newId <*> drawWeight <*> drawApproved

drawWeight :: Draw Int
drawWeight = (1 +) <$> below 10

pick :: Vector a -> Draw a
pick items = (items !) <$> below (V.length items)

drawAction :: Snapshot -> Draw Action
drawAction snapshot = do
  campaign <- pick snapshot.campaigns
  lineItem <- pick campaign.lineItems
  creative <- pick lineItem.creatives
  let inLineItem = LineItemPath campaign.id lineItem.id
      at = CreativePath inLineItem creative.id
  below 11 >>= \case
    0 -> RenameCampaign campaign.id . ("Campaign " <>) . T.show <$> below 1000
    1 -> SetBudget campaign.id <$> drawBudget
    2 -> SetPaused campaign.id . (== 1) <$> below 2
    3 -> AddLineItem campaign.id <$> drawLineItem (pure 1) (pure False)
    4 -> pure (RemoveLineItem inLineItem)
    5 -> SetBid inLineItem <$> drawBid
    6 -> Deliver inLineItem . (1 +) <$> below 1000
    7 -> AddCreative inLineItem <$> drawCreative (pure False)
    8 -> pure (RemoveCreative at)
    9 -> SetWeight at <$> drawWeight
    _ -> pure (Approve at)

hashSnapshot :: Hash -> Snapshot -> Hash
hashSnapshot start snapshot = V.foldl' hashCampaign (addInt start snapshot.revision) snapshot.campaigns
  where
    hashCampaign hash c = V.foldl' hashLineItem (foldl' addInt named numbers) c.lineItems
      where
        named = hash `addInt` c.id `addString` c.name
        numbers = [c.budgetCents, fromEnum c.paused, V.length c.lineItems]
    hashLineItem hash l = foldl' addInt hash [l.id, l.bidCents, l.impressions, V.length l.creatives, approvedWeight l]
    approvedWeight l = V.sum (V.map (.weight) (V.filter (.approved) l.creatives))

hashTotals :: Hash -> Snapshot -> Hash
hashTotals hash snapshot = hash `addInt` snapshot.revision `addInt` budget `addInt` delivered
  where
    budget = V.sum (V.map (.budgetCents) snapshot.campaigns)
    delivered = V.sum (V.map (\campaign -> V.sum (V.map (.impressions) campaign.lineItems)) snapshot.campaigns)

data Progress = Progress {history :: History, hash :: Hash}

takeStep :: Progress -> Int -> Draw Progress
takeStep (Progress before hash) step = do
  undoes <- (== 0) <$> below 50
  history <- if undoes then travel else (`dispatch` before) <$> drawAction before.present
  pure $! Progress history (if step `rem` stepsPerHash == 0 then hashSnapshot hash history.present else hash)
  where
    travel = do
      undos <- (1 +) <$> below 60
      redos <- below (undos + 1)
      pure (times redos redo (times undos undo before))

iteration :: Snapshot -> Int -> Word32 -> Word32
iteration present lastId seed = hashValue (foldl' hashTotals end.hash end.history.past)
  where
    start = Progress History {past = Empty, present, future = []} newHash
    end = evalState (evalStateT (foldM takeStep start [1 .. steps]) (newRng seed)) lastId

main :: IO ()
main = do
  setup <- prepared (runState (evalStateT drawFirst (newRng 5)) 0)
  run $ \i -> do
    (present, lastId) <- opaque setup
    pure (iteration present lastId (fromIntegral i))
