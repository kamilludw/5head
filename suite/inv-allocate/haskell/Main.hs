module Main (main) where

import Control.DeepSeq (NFData)
import Control.Monad (filterM, foldM)
import Control.Monad.ST (ST, runST)
import Control.Monad.State.Strict (State, evalState)
import Data.Bits (testBit, xor)
import Data.Foldable (toList)
import Data.HashMap.Strict (HashMap)
import Data.HashMap.Strict qualified as HashMap
import Data.HashSet (HashSet)
import Data.HashSet qualified as HashSet
import Data.IntMap.Strict (IntMap)
import Data.IntMap.Strict qualified as IntMap
import Data.IntSet qualified as IntSet
import Data.List (sortOn)
import Data.Ord (Down (..))
import Data.Text (Text)
import Data.Vector.Strict (Vector, (!))
import Data.Vector.Strict qualified as V
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable (MVector)
import Data.Vector.Unboxed.Mutable qualified as M
import Data.Word (Word32)
import GHC.Generics (Generic)
import Lib
import Lib.Pool

-- --- Min-cost max-flow by the primal-dual method

data Arc = Arc {from :: Int, to :: Int, capacity :: Int, cost :: Int}

-- | How much flows in all, what it costs, and how much goes through each arc.
data Flow = Flow {total :: Int, totalCost :: Int, perArc :: U.Vector Int}

-- | Arc @a@ becomes edge @2 * a@, and edge @2 * a + 1@ is its reverse, whose residual is the arc's flow.
data Network s = Network
  { targets :: U.Vector Int,
    costs :: U.Vector Int,
    -- | The edges that leave each node.
    adjacency :: Vector (U.Vector Int),
    residuals :: MVector s Int,
    potentials :: MVector s Int
  }

makeNetwork :: Int -> [Arc] -> ST s (Network s)
makeNetwork nodes arcs = do
  residuals <- U.thaw (inPairs (\arc -> (arc.capacity, 0)))
  potentials <- M.replicate nodes 0
  pure
    Network
      { targets = inPairs (\arc -> (arc.to, arc.from)),
        costs = inPairs (\arc -> (arc.cost, -arc.cost)),
        adjacency = V.map (U.fromList . reverse) leaving,
        residuals,
        potentials
      }
  where
    inPairs both = U.fromList (concat [[forth, back] | arc <- arcs, let (forth, back) = both arc])
    leaving = V.accum (flip (:)) (V.replicate nodes []) (zip (concat [[arc.from, arc.to] | arc <- arcs]) [0 ..])

-- | Sends as much as possible from source to sink, at the lowest cost for that amount. Costs must not be negative.
minCostMaxFlow :: Int -> Int -> Int -> [Arc] -> Flow
minCostMaxFlow nodes source sink arcs = runST $ do
  network <- makeNetwork nodes arcs
  let go total totalCost = do
        isReachable <- raisePotentials network source sink
        if isReachable
          then do
            pushed <- pushAll network source sink
            price <- (-) <$> M.read network.potentials sink <*> M.read network.potentials source
            go (total + pushed) (totalCost + pushed * price)
          else do
            residuals <- U.freeze network.residuals
            pure Flow {total, totalCost, perArc = U.generate (length arcs) (\arc -> residuals U.! (2 * arc + 1))}
  go 0 0

reducedCost :: Network s -> Int -> Int -> ST s Int
reducedCost network node edge = do
  here <- M.read network.potentials node
  there <- M.read network.potentials (network.targets U.! edge)
  pure (network.costs U.! edge + here - there)

-- | Makes the shortest paths to the sink free under reduced costs. False if the sink is out of reach.
raisePotentials :: Network s -> Int -> Int -> ST s Bool
raisePotentials network source sink = do
  distances <- M.replicate (V.length network.adjacency) maxBound
  M.write distances source 0
  settle network distances sink (IntMap.singleton 0 [source])
  limit <- M.read distances sink
  if limit == maxBound
    then pure False
    else do
      M.iforM_ distances $ \node distance -> M.modify network.potentials (+ min distance limit) node
      pure True

-- | Empties the buckets in order of distance until the sink's is next. Free edges add to the bucket just taken.
settle :: Network s -> MVector s Int -> Int -> IntMap [Int] -> ST s ()
settle network distances sink buckets = case IntMap.minViewWithKey buckets of
  Nothing -> pure ()
  Just ((distance, nodes), later) -> do
    limit <- M.read distances sink
    if distance >= limit then pure () else foldM (visit distance) later nodes >>= settle network distances sink
  where
    visit distance later node = do
      nearest <- M.read distances node
      if nearest == distance then U.foldM' (relax distance node) later (network.adjacency ! node) else pure later
    relax distance node later edge = do
      residual <- M.read network.residuals edge
      if residual == 0
        then pure later
        else do
          next <- (distance +) <$> reducedCost network node edge
          let target = network.targets U.! edge
          known <- M.read distances target
          if next >= known
            then pure later
            else IntMap.insertWith (++) next [target] later <$ M.write distances target next

-- | Dinic's algorithm over the free edges.
pushAll :: Network s -> Int -> Int -> ST s Int
pushAll network source sink = go 0
  where
    go pushed = do
      levels <- assignLevels network source
      isReachable <- (/= unreached) <$> M.read levels sink
      if isReachable
        then do
          nextEdges <- M.replicate (V.length network.adjacency) 0
          more <- push network levels nextEdges sink source maxBound
          go (pushed + more)
        else pure pushed

unreached :: Int
unreached = -1

-- | Numbers the nodes by steps from the source over free edges.
assignLevels :: Network s -> Int -> ST s (MVector s Int)
assignLevels network source = do
  levels <- M.replicate (V.length network.adjacency) unreached
  M.write levels source 0
  let go _ [] = pure levels
      go level frontier = foldM (visit level) [] frontier >>= go (level + 1)
      visit level found node = U.foldM' (reach level node) found (network.adjacency ! node)
      reach level node found edge = do
        let target = network.targets U.! edge
        residual <- M.read network.residuals edge
        known <- M.read levels target
        if residual == 0 || known /= unreached
          then pure found
          else do
            cost <- reducedCost network node edge
            if cost /= 0 then pure found else (target : found) <$ M.write levels target level
  go 1 [source]

-- | Sends up to @limit@ from the node to the sink along free edges, one level at a time. @nextEdges@ has, per node, the
-- first edge that this blocking flow has not used up.
push :: Network s -> MVector s Int -> MVector s Int -> Int -> Int -> Int -> ST s Int
push network levels nextEdges sink = pushFrom
  where
    pushFrom node limit
      | node == sink = pure limit
      | otherwise = do
          level <- M.read levels node
          let edges = network.adjacency ! node
              go pushed = do
                next <- M.read nextEdges node
                if next == U.length edges
                  then pure pushed
                  else do
                    more <- pushAlong node level (edges U.! next) (limit - pushed)
                    if pushed + more == limit
                      then pure limit
                      else M.write nextEdges node (next + 1) >> go (pushed + more)
          go 0
    pushAlong node level edge limit = do
      let target = network.targets U.! edge
      residual <- M.read network.residuals edge
      targetLevel <- M.read levels target
      if residual == 0 || targetLevel /= level + 1
        then pure 0
        else do
          cost <- reducedCost network node edge
          if cost /= 0
            then pure 0
            else do
              amount <- pushFrom target (min residual limit)
              M.modify network.residuals (subtract amount) edge
              M.modify network.residuals (+ amount) (edge `xor` 1)
              pure amount

-- --- Campaigns

-- | A screen in one daypart, with the blocks a week holds.
data Slot = Slot {screen :: Screen, daypart :: Int, capacity :: Int}
  deriving stock (Generic)

instance NFData Slot

data Campaign = Campaign
  { id :: Int,
    goal :: Int,
    countries :: HashSet Text,
    -- | What a block on each targeted venue costs on top of the screen's own price.
    venuePenalties :: HashMap Text Int,
    -- | Bit @d@ is set if daypart @d@ is targeted.
    dayparts :: Int,
    category :: Int
  }

data Offer = Offer {slot :: Slot, cost :: Int}

data Row = Row {screenId :: Int, daypart :: Int, blocks :: Int}

data Allocation = Allocation {campaign :: Campaign, delivered :: Int, shortfall :: Int, totalCost :: Int, rows :: [Row]}

makeSlots :: Screen -> [Slot]
makeSlots screen =
  [Slot {screen, daypart, capacity} | (daypart, capacity) <- zip [0 ..] (U.toList blocks), capacity > 0]
  where
    blocks = U.map (`quot` 1000) (U.accumulate (+) (U.replicate 5 0) (U.imap inDaypart (hourlyImpressions screen)))
    inDaypart hour impressions = (length (takeWhile (<= hour `rem` 24) [6, 10, 16, 20]), impressions)

drawCampaign :: Int -> State Rng Campaign
drawCampaign number = do
  goal <- (100 +) <$> below 900
  targeted <- filterM (const ((== 0) <$> below 4)) (toList countries)
  penalties <- mapM (\venue -> (venue,) <$> below 12) (toList venues)
  dayparts <- (1 +) <$> below 31
  category <- below 24
  pure
    Campaign
      { id = number,
        goal,
        countries = HashSet.fromList targeted,
        venuePenalties = HashMap.fromList (filter ((< 8) . snd) penalties),
        dayparts,
        category
      }

-- | The cost of a block of this slot, or nothing if the campaign does not target it.
blockCost :: Campaign -> Slot -> Maybe Int
blockCost campaign Slot {screen, daypart}
  | not (testBit campaign.dayparts daypart) || testBit screen.blockedCategories campaign.category = Nothing
  | not (HashSet.member screen.country campaign.countries) = Nothing
  | otherwise = (1 + screen.floorCents `quot` 200 +) <$> HashMap.lookup screen.venue campaign.venuePenalties

allocate :: Vector Slot -> U.Vector Int -> [Campaign] -> (Flow, [Allocation])
allocate slots freeBlocks campaigns = (flow, sortOn (\a -> (Down a.shortfall, a.campaign.id)) allocations)
  where
    (source, sink, firstCampaign) = (0, 1, 2)
    firstSlot = firstCampaign + length campaigns
    slotNodes = [firstSlot ..]
    slotArcs =
      [Arc {from = node, to = sink, capacity, cost = 0} | (node, capacity) <- zip slotNodes (U.toList freeBlocks)]

    offersOf campaign =
      [ (node, Offer {slot, cost})
      | (node, slot) <- zip slotNodes (toList slots),
        Just cost <- [blockCost campaign slot]
      ]
    offers = map offersOf campaigns
    campaignArcs (node, campaign, eligible) =
      Arc {from = source, to = node, capacity = campaign.goal, cost = 0}
        : [Arc {from = node, to = slot, capacity = campaign.goal, cost = offer.cost} | (slot, offer) <- eligible]

    flow =
      minCostMaxFlow (firstSlot + V.length slots) source sink $
        slotArcs ++ concatMap campaignArcs (zip3 [firstCampaign ..] campaigns offers)

    -- Where the arcs to each campaign's offers begin; the one from the source is just before.
    firstArcs = scanl (\arc eligible -> arc + length eligible + 1) (V.length slots + 1) offers
    allocations = zipWith3 toAllocation campaigns (map (map snd) offers) firstArcs
    toAllocation campaign eligible firstArc =
      Allocation
        { campaign,
          delivered,
          shortfall = campaign.goal - delivered,
          totalCost = sum [offer.cost * blocks | (offer, blocks) <- used],
          rows = sortOn (\row -> (Down row.blocks, row.screenId, row.daypart)) (map toRow used)
        }
      where
        used = filter ((> 0) . snd) (zip eligible (U.toList (U.drop firstArc flow.perArc)))
        delivered = sum (map snd used)
    toRow (offer, blocks) = Row {screenId = offer.slot.screen.id, daypart = offer.slot.daypart, blocks}

hashAllocation :: Hash -> Allocation -> Hash
hashAllocation hash Allocation {campaign, delivered, shortfall, totalCost, rows} = foldl' hashRow summed rows
  where
    screens = IntSet.fromList (map (.screenId) rows)
    averageCost = if delivered == 0 then 0 else fromIntegral totalCost / fromIntegral delivered
    summed = foldl' addInt hash [campaign.id, delivered, shortfall, IntSet.size screens] `addFloat` averageCost
    hashRow h row = foldl' addInt h [row.screenId, row.daypart, row.blocks]

iteration :: Vector Slot -> Word32 -> Word32
iteration slots seed = hashValue (foldl' hashAllocation totals allocations)
  where
    totals = newHash `addInt` flow.total `addInt` flow.totalCost
    (flow, allocations) = flip evalState (newRng seed) $ do
      freeBlocks <- U.mapM (\capacity -> (\n -> capacity - capacity * n `quot` 100) <$> below 60) capacities
      allocate slots freeBlocks <$> mapM drawCampaign [1 .. 60]
    capacities = U.convert (V.map (.capacity) slots)

main :: IO ()
main = do
  slots <- prepared (V.fromList (concatMap makeSlots (makePool 600 4)))
  run $ \i -> do
    everySlot <- opaque slots
    pure (iteration everySlot (fromIntegral i))
