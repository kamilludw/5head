{-# LANGUAGE DerivingVia #-}

-- | Pure rules of the market. No I/O; see spec/SPEC.md.
module Domain
  ( Outcome (..),
    outcomeName,
    opposite,
    Maker (..),
    Fill (..),
    Match (..),
    matchOrder,
    Trade (..),
    Analytics,
    analyse,
    Simulation,
    simulate,
    payouts,
  )
where

import Control.Monad.ST (ST)
import Data.Aeson (FromJSON (..), ToJSON, withText)
import Data.Bits (shiftL, shiftR, xor)
import Data.IntMap.Strict (IntMap)
import Data.IntMap.Strict qualified as IntMap
import Data.List (sortOn)
import Data.Ord (Down (..))
import Data.Text (Text)
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable (STVector)
import Data.Vector.Unboxed.Mutable qualified as M
import Data.Word (Word32)
import GHC.Generics (Generic, Generically (..))

data Outcome = Yes | No
  deriving stock (Eq)

instance FromJSON Outcome where
  parseJSON = withText "Outcome" $ \case
    "yes" -> pure Yes
    "no" -> pure No
    _ -> fail "neither yes nor no"

outcomeName :: Outcome -> Text
outcomeName Yes = "yes"
outcomeName No = "no"

opposite :: Outcome -> Outcome
opposite Yes = No
opposite No = Yes

data Maker = Maker {orderId :: Int, userId :: Int, price :: Int, remaining :: Int}

data Fill = Fill {maker :: Maker, qty :: Int, takerPrice :: Int}

data Match = Match {fills :: [Fill], remaining :: Int, spent :: Int}

-- | The makers must be the crossing orders, best first.
matchOrder :: Int -> Int -> [Maker] -> Match
matchOrder price qty = go [] qty 0
  where
    go fills remaining spent (maker : makers)
      | remaining > 0 =
          let filled = min remaining maker.remaining
              takerPrice = 100 - maker.price
           in go (Fill {maker, qty = filled, takerPrice} : fills) (remaining - filled) (spent + filled * takerPrice) makers
    go fills remaining spent _ = Match {fills = reverse fills, remaining, spent = spent + remaining * price}

data Trade = Trade {yesPrice :: Int, qty :: Int, makerId :: Int, takerId :: Int, takerIsYes :: Bool, time :: Int}

data Candle = Candle {t :: Int, o :: Int, h :: Int, l :: Int, c :: Int, v :: Int}
  deriving stock (Generic)
  deriving (ToJSON) via Generically Candle

data Trader = Trader {userId :: Int, volume :: Int, pnl :: Int}
  deriving stock (Generic)
  deriving (ToJSON) via Generically Trader

data Analytics = Analytics
  { trades :: Int,
    lastPrice :: Maybe Int,
    vwapMilli :: Int,
    candles :: [Candle],
    topTraders :: [Trader]
  }
  deriving stock (Generic)
  deriving (ToJSON) via Generically Analytics

-- | What the trades so far add up to. The newest candle comes first.
data Totals = Totals {notional :: Int, volume :: Int, candles :: [Candle], traders :: IntMap Trader}

-- | The trades must be oldest first.
analyse :: Int -> [Trade] -> Analytics
analyse bucket trades =
  Analytics
    { trades = length trades,
      lastPrice = if null trades then Nothing else Just lastPrice,
      vwapMilli = if totals.volume == 0 then 0 else 1000 * totals.notional `quot` totals.volume,
      candles = reverse totals.candles,
      topTraders = take 10 (sortOn (\trader -> (Down trader.volume, trader.userId)) (IntMap.elems totals.traders))
    }
  where
    lastPrice = (last trades).yesPrice
    totals = foldl' (addTrade bucket lastPrice) (Totals 0 0 [] IntMap.empty) trades

addTrade :: Int -> Int -> Totals -> Trade -> Totals
addTrade bucket lastPrice totals trade =
  Totals
    { notional = totals.notional + trade.yesPrice * trade.qty,
      volume = totals.volume + trade.qty,
      candles = addToCandles bucket trade totals.candles,
      traders = credit trade.makerId (-takerPnl) (credit trade.takerId takerPnl totals.traders)
    }
  where
    yesPnl = (lastPrice - trade.yesPrice) * trade.qty
    takerPnl = if trade.takerIsYes then yesPnl else -yesPnl
    credit userId pnl = IntMap.insertWith both userId Trader {userId, volume = trade.qty, pnl}
    both new old = Trader {userId = old.userId, volume = old.volume + new.volume, pnl = old.pnl + new.pnl}

addToCandles :: Int -> Trade -> [Candle] -> [Candle]
addToCandles bucket trade candles = case candles of
  candle : done | candle.t == t -> extend candle : done
  _ -> Candle {t, o = p, h = p, l = p, c = p, v = trade.qty} : candles
  where
    t = trade.time - trade.time `rem` bucket
    p = trade.yesPrice
    extend candle =
      Candle {t, o = candle.o, h = max candle.h p, l = min candle.l p, c = p, v = candle.v + trade.qty}

data Simulation = Simulation
  { paths :: Int,
    steps :: Int,
    yes :: Int,
    no :: Int,
    undecided :: Int,
    meanMilli :: Int,
    percentiles :: [Int]
  }
  deriving stock (Generic)
  deriving (ToJSON) via Generically Simulation

simulate :: Int -> Int -> Int -> Word32 -> Simulation
simulate start paths steps seed =
  Simulation
    { paths,
      steps,
      yes,
      no,
      undecided = paths - yes - no,
      meanMilli = 1000 * U.sum (U.imap (*) histogram) `quot` paths,
      percentiles = map percentile [5, 25, 50, 75, 95]
    }
  where
    ((yes, no), histogram) = U.createT $ do
      counts <- M.replicate 101 0
      ended <- walkPaths counts (fromIntegral start) paths steps (if seed == 0x9e3779b9 then 1 else seed `xor` 0x9e3779b9)
      pure (ended, counts)
    cumulative = U.scanl1' (+) histogram
    percentile q = U.length (U.takeWhile (< (paths * q + 99) `quot` 100) cumulative)

-- | Counts the bucket each path ends in, and returns how many ended at YES and at NO.
walkPaths :: STVector s Int -> Double -> Int -> Int -> Word32 -> ST s (Int, Int)
walkPaths counts start paths steps = nextPath paths 0 0
  where
    nextPath 0 !yes !no !_ = pure (yes, no)
    nextPath left yes no seed = step steps start seed
      where
        step 0 !p !s = end (floor p) yes no s
        step n p s
          | moved <= 0 = end 0 yes (no + 1) next
          | moved >= 100 = end 100 (yes + 1) no next
          | otherwise = step (n - 1) moved next
          where
            next = xorshift s
            moved = p + (fromIntegral next / 4294967296 - 0.5) * 8
        end bucket yes' no' s = M.modify counts (+ 1) bucket >> nextPath (left - 1) yes' no' s

xorshift :: Word32 -> Word32
xorshift s0 = s2 `xor` (s2 `shiftL` 5)
  where
    s1 = s0 `xor` (s0 `shiftL` 13)
    s2 = s1 `xor` (s1 `shiftR` 17)

-- | Sums what each user is owed, by user id ascending, leaving out users owed nothing.
payouts :: [(Int, Int)] -> [(Int, Int)]
payouts = IntMap.toAscList . IntMap.filter (> 0) . IntMap.fromListWith (+)
