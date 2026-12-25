module Main (main) where

import Control.DeepSeq (NFData)
import Control.Monad (filterM, foldM, replicateM)
import Control.Monad.ST (ST, runST)
import Control.Monad.State.Strict (State, StateT, lift, runState, runStateT)
import Data.Maybe (fromMaybe)
import Data.Text (Text)
import Data.Vector qualified as Lazy
import Data.Vector.Strict (Vector, (!))
import Data.Vector.Strict qualified as V
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable (STVector)
import Data.Vector.Unboxed.Mutable qualified as M
import GHC.Generics (Generic)
import Lib
import Lib.Math (exp, ln)
import Lib.Pool (Screen (..), countries, makePool, venues)
import Prelude hiding (exp)

campaignCount, categoryCount, marketCount, kindCount, groupCount, moveCount :: Int
campaignCount = 30
categoryCount = 6
marketCount = 12
kindCount = 4
groupCount = marketCount * kindCount
moveCount = 320_000

centsPerUnit, frequency, abroad, crowding, concentration, missing :: Double
centsPerUnit = 10_000
-- How often each person sees the network in a week.
frequency = 20
-- What people outside its home markets are worth to a campaign, against 1 at home.
abroad = 0.25
crowding = 0.5
concentration = 0.2
missing = 6

hottest, coldest, hopeless :: Double
hottest = 30
coldest = 0.05
-- 'exp' of less than this is as good as never.
hopeless = -30

data Group = Group
  { market :: Int,
    people :: Double,
    impressionsPerUnit :: Double,
    -- | Units that all campaigns can spend before they get in each other's way.
    comfortable :: Int,
    -- | Most units per category.
    categoryCap :: Int
  }
  deriving stock (Generic)

instance NFData Group

data Campaign = Campaign
  { category :: Int,
    budget :: Int,
    -- | Units it can spend in one market without a penalty.
    marketLimit :: Int,
    -- | Value of a thousand people, by group.
    values :: U.Vector Double,
    -- | Least units, by market.
    minimums :: U.Vector Int
  }

indexOf :: Lazy.Vector Text -> Text -> Int
indexOf names name = fromMaybe (error "the pool uses only known names") (Lazy.elemIndex name names)

makeGroups :: Lazy.Vector Screen -> Vector Group
makeGroups pool = V.generate groupCount makeGroup
  where
    totals = U.accumulate plus (U.replicate groupCount (0, 0, 0)) (U.convert (Lazy.map toEntry pool))
    plus (screens, audience, floors) (impressions, cents) = (screens + 1, audience + impressions, floors + cents)
    toEntry s = (groupOf s, (s.weeklyImpressions, s.floorCents))
    groupOf s = indexOf countries s.country * kindCount + indexOf venues s.venue `rem` kindCount
    makeGroup g =
      Group
        { market = g `quot` kindCount,
          people = fromIntegral audience / frequency,
          impressionsPerUnit = centsPerUnit / fromIntegral price * 1000,
          comfortable = truncate (sellableCents / 4 / centsPerUnit),
          categoryCap = truncate (sellableCents * 12 / 100 / centsPerUnit)
        }
      where
        (screens, audience, floors) = totals U.! g :: (Int, Int, Int)
        price = floors `quot` screens
        sellableCents = fromIntegral (audience * price) / 1000 :: Double

drawCampaign :: State Rng Campaign
drawCampaign = do
  category <- below categoryCount
  budget <- (40 +) <$> below 120
  kindValues <- U.replicateM kindCount ((0.5 +) <$> float)
  marketValues <- U.replicateM marketCount ((\n -> if n == 0 then 1 else abroad) <$> below 3)
  minimums <- replicateM 3 $ do
    market <- below marketCount
    percentage <- (5 +) <$> below 10
    pure (market, budget * percentage `quot` 100)
  let value g = kindValues U.! (g `rem` kindCount) * marketValues U.! (g `quot` kindCount)
  pure
    Campaign
      { category,
        budget,
        marketLimit = budget `quot` 4,
        values = U.generate groupCount value,
        minimums = U.replicate marketCount 0 U.// minimums
      }

valueOf :: Double -> Group -> Int -> Double
valueOf valuePerThousand group units = valuePerThousand * reached / 1000
  where
    reached = group.people * (1 - exp (-(fromIntegral units * group.impressionsPerUnit) / group.people))

crowdingPenalty :: Group -> Int -> Double
crowdingPenalty group units = crowding * excess * excess
  where
    excess = fromIntegral (max 0 (units - group.comfortable))

marketPenalty :: Campaign -> Int -> Int -> Double
marketPenalty campaign market units = concentration * excess * excess + missing * short
  where
    excess = fromIntegral (max 0 (units - campaign.marketLimit))
    short = fromIntegral (max 0 (campaign.minimums U.! market - units))

-- | Units per campaign and group, with the totals that the limits and penalties need. Tables are row by row.
data Plan s = Plan
  { campaigns :: Vector Campaign,
    groups :: Vector Group,
    unitsIn :: STVector s Int,
    spent :: STVector s Int,
    byGroup :: STVector s Int,
    byCategory :: STVector s Int,
    byMarket :: STVector s Int
  }

newPlan :: Vector Campaign -> Vector Group -> ST s (Plan s)
newPlan campaigns groups =
  Plan campaigns groups
    <$> M.replicate (campaignCount * groupCount) 0
    <*> M.replicate campaignCount 0
    <*> M.replicate groupCount 0
    <*> M.replicate (categoryCount * groupCount) 0
    <*> M.replicate (campaignCount * marketCount) 0

budgetLeft :: Plan s -> Int -> ST s Int
budgetLeft plan c = ((plan.campaigns ! c).budget -) <$> M.read plan.spent c

roomInCategory :: Plan s -> Int -> Int -> ST s Int
roomInCategory plan c g =
  ((plan.groups ! g).categoryCap -) <$> M.read plan.byCategory ((plan.campaigns ! c).category * groupCount + g)

-- | Units beyond the campaign's minimum in the market; negative if some are missing.
surplus :: Plan s -> Int -> Int -> ST s Int
surplus plan c market = subtract minimum' <$> M.read plan.byMarket (c * marketCount + market)
  where
    minimum' = (plan.campaigns ! c).minimums U.! market

-- | What the score would gain from @delta@ more units.
gain :: Plan s -> Int -> Int -> Int -> ST s Double
gain plan c g delta = do
  units <- M.read plan.unitsIn (c * groupCount + g)
  inGroup <- M.read plan.byGroup g
  inMarket <- M.read plan.byMarket (c * marketCount + group.market)
  pure $!
    valueOf value group (units + delta)
      - valueOf value group units
      - (crowdingPenalty group (inGroup + delta) - crowdingPenalty group inGroup)
      - (marketPenalty campaign group.market (inMarket + delta) - marketPenalty campaign group.market inMarket)
  where
    campaign = plan.campaigns ! c
    group = plan.groups ! g
    value = campaign.values U.! g

spend :: Plan s -> Int -> Int -> Int -> ST s ()
spend plan c g delta = do
  M.modify plan.unitsIn (+ delta) (c * groupCount + g)
  M.modify plan.spent (+ delta) c
  M.modify plan.byGroup (+ delta) g
  M.modify plan.byCategory (+ delta) ((plan.campaigns ! c).category * groupCount + g)
  M.modify plan.byMarket (+ delta) (c * marketCount + (plan.groups ! g).market)

scoreOf :: Plan s -> ST s Double
scoreOf plan = do
  ofCampaigns <- foldM addCampaign 0 [0 .. campaignCount - 1]
  foldM addGroup ofCampaigns [0 .. groupCount - 1]
  where
    addCampaign total c = do
      let campaign = plan.campaigns ! c
          addValue !score g = do
            units <- M.read plan.unitsIn (c * groupCount + g)
            pure $! score + valueOf (campaign.values U.! g) (plan.groups ! g) units
          addPenalty !score market = do
            units <- M.read plan.byMarket (c * marketCount + market)
            pure $! score - marketPenalty campaign market units
      valued <- foldM addValue total [0 .. groupCount - 1]
      foldM addPenalty valued [0 .. marketCount - 1]
    addGroup !score g = do
      units <- M.read plan.byGroup g
      pure $! score - crowdingPenalty (plan.groups ! g) units

-- | Returns the score reached and the number of moves kept.
anneal :: forall s. Plan s -> StateT Rng (ST s) (Double, Int)
anneal plan = lift (scoreOf plan) >>= \score -> go moveCount hottest score 0
  where
    cooling = exp (ln (coldest / hottest) / fromIntegral moveCount)

    go :: Int -> Double -> Double -> Int -> StateT Rng (ST s) (Double, Int)
    go 0 _ !score !kept = pure (score, kept)
    go left hotter score kept = do
      let temperature = hotter * cooling
          skip = go (left - 1) temperature score kept
      c <- below campaignCount
      a <- below groupCount
      b <- below groupCount
      units <- (1 +) <$> below 4
      kind <- below 4
      let takes = kind /= 1
          adds = kind /= 0
      isAllowed <- lift (allows c a b units takes adds)
      if not isAllowed
        then skip
        else do
          taken <- lift (if takes then gain plan c a (-units) <* spend plan c a (-units) else pure 0)
          added <- lift (if adds then gain plan c b units <* spend plan c b units else pure 0)
          let change = taken + added
          isKept <- accepts change (change / temperature)
          if isKept
            then go (left - 1) temperature (score + change) (kept + 1)
            else do
              lift (if takes then spend plan c a units else pure ())
              lift (if adds then spend plan c b (-units) else pure ())
              skip

    allows :: Int -> Int -> Int -> Int -> Bool -> Bool -> ST s Bool
    allows c a b units takes adds = do
      there <- M.read plan.unitsIn (c * groupCount + a)
      room <- roomInCategory plan c b
      left <- budgetLeft plan c
      pure $
        (not takes || there >= units)
          && (not adds || room >= units)
          && (if takes then not adds || a /= b else left >= units)

    accepts :: Double -> Double -> StateT Rng (ST s) Bool
    accepts change ratio
      | change >= 0 = pure True
      | ratio > hopeless = (< exp ratio) <$> float
      | otherwise = pure False

-- | The group among those allowed where @delta@ more units gain most; the first of equals.
bestGroup :: Plan s -> Int -> Int -> (Int -> ST s Bool) -> ST s (Maybe Int)
bestGroup plan c delta isAllowed = do
  allowed <- filterM isAllowed [0 .. groupCount - 1]
  gains <- mapM (\g -> gain plan c g delta) allowed
  pure (fst <$> foldl' better Nothing (zip allowed gains))
  where
    better (Just best) next | snd next <= snd best = Just best
    better _ next = Just next

-- | Moves single units until every campaign has its minimums, or cannot; returns how many it moved.
repair :: forall s. Plan s -> ST s Int
repair plan = sum <$> sequence [fill c market 0 | c <- [0 .. campaignCount - 1], market <- [0 .. marketCount - 1]]
  where
    fill :: Int -> Int -> Int -> ST s Int
    fill c market moved = do
      left <- surplus plan c market
      isMoved <- if left < 0 then moveInto plan c market else pure False
      if isMoved then fill c market (moved + 1) else pure moved

-- | Gives the campaign one more unit in the market; false if there is no room or nothing to spare.
moveInto :: Plan s -> Int -> Int -> ST s Bool
moveInto plan c market = bestGroup plan c 1 hasRoom >>= maybe (pure False) fill
  where
    hasRoom g
      | (plan.groups ! g).market == market = (> 0) <$> roomInCategory plan c g
      | otherwise = pure False
    canSpare g
      | other == market = pure False
      | otherwise = do
          units <- M.read plan.unitsIn (c * groupCount + g)
          left <- surplus plan c other
          pure (units > 0 && left > 0)
      where
        other = (plan.groups ! g).market
    fill to = do
      left <- budgetLeft plan c
      if left > 0
        then True <$ spend plan c to 1
        else bestGroup plan c (-1) canSpare >>= maybe (pure False) (shiftTo to)
    shiftTo to from = do
      spend plan c from (-1)
      spend plan c to 1
      pure True

iteration :: Vector Group -> Rng -> Hash
iteration groups rng = runST $ do
  let (campaigns, drawn) = runState (V.replicateM campaignCount drawCampaign) rng
  plan <- newPlan campaigns groups
  ((score, kept), _) <- runStateT (anneal plan) drawn
  moved <- repair plan
  surpluses <- sequence [surplus plan c market | c <- [0 .. campaignCount - 1], market <- [0 .. marketCount - 1]]
  let short = sum (map (max 0 . negate) surpluses)
  repaired <- scoreOf plan
  units <- M.foldl' addInt newHash plan.unitsIn
  pure $! foldl' addInt (units `addFloat` score `addFloat` repaired) [kept, moved, short]

main :: IO ()
main = do
  known <- prepared (makeGroups (makePool 1_000 7))
  run $ \i -> do
    groups <- opaque known
    pure (hashValue (iteration groups (newRng (fromIntegral i))))
