{-# LANGUAGE MultiWayIf #-}

module Main (main) where

import Control.DeepSeq (NFData)
import Control.Monad (foldM, forM)
import Control.Monad.ST (ST, runST)
import Control.Monad.State.Strict (StateT, evalStateT, lift)
import Data.Bits (shiftR, testBit)
import Data.Sequence (Seq, (|>))
import Data.Sequence qualified as Seq
import Data.Vector (Vector, (!))
import Data.Vector qualified as V
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable (MVector)
import Data.Vector.Unboxed.Mutable qualified as M
import Data.Word (Word32, Word8)
import GHC.Generics (Generic)
import Lib
import Lib.Pool

screens, days, hours, week :: Int
screens = 3000
days = 42
hours = days * 24
week = 168

-- | Bit 0 is Monday.
weekdayMasks :: Vector Int
weekdayMasks = V.fromList [0b111_1111, 0b111_1111, 0b001_1111, 0b110_0000]

-- | From an hour up to another.
data Span = Span {from :: Int, to :: Int}

dayparts :: Vector Span
dayparts = V.fromList [Span 6 10, Span 10 16, Span 16 20, Span 20 24, Span 6 20, Span 0 24]

data Request = Request {screens :: U.Vector Int, days :: U.Vector Int, daypart :: Span, share :: Word8}

data Inventory = Inventory
  { pool :: Vector Screen,
    -- | Impressions, one row of a week per screen.
    expected :: U.Vector Int,
    byCountry :: Vector (U.Vector Int)
  }
  deriving stock (Generic)

instance NFData Inventory

makeInventory :: Inventory
makeInventory = Inventory {pool, expected, byCountry = V.map screensIn countries}
  where
    pool = makePool screens 5
    expected = U.concat (map hourlyImpressions (V.toList pool))
    screensIn country = U.filter (\n -> (pool ! n).country == country) (U.enumFromN 0 screens)

drawRequest :: Inventory -> StateT Rng (ST s) Request
drawRequest inventory = do
  candidates <- (inventory.byCountry !) <$> below 12
  count <- (\n -> min (20 + n) (U.length candidates)) <$> below 100
  first <- below (U.length candidates - count + 1)
  firstDay <- below days
  dayCount <- (1 +) <$> below (min 28 (days - firstDay))
  weekdays <- (weekdayMasks !) <$> below 4
  daypart <- (dayparts !) <$> below 6
  share <- (\n -> 5 * (1 + fromIntegral n)) <$> below 8
  pure
    Request
      { screens = U.slice first count candidates,
        days = U.filter (\day -> testBit weekdays (day `rem` 7)) (U.enumFromN firstDay dayCount),
        daypart,
        share
      }

data Calendar s = Calendar
  { inventory :: Inventory,
    -- | Percent, one row of hours per screen.
    free :: MVector s Word8
  }

-- | The first screen and hour that is short.
data Conflict = Conflict Int Int

data Availability = Availability {lowestFree :: Int, freeImpressions :: Int, freeScreens :: Int}

newCalendar :: Inventory -> ST s (Calendar s)
newCalendar inventory = Calendar inventory <$> M.replicate (screens * hours) 100

-- | The hours of the daypart in which the screen is open; may be empty.
openHours :: Inventory -> Int -> Span -> Span
openHours inventory screen daypart = Span {from, to = max from (min daypart.to s.closeHour)}
  where
    s = inventory.pool ! screen
    from = max daypart.from s.openHour

-- | The hours that a request covers on one screen and day.
freeOn :: Calendar s -> Int -> Int -> Span -> MVector s Word8
freeOn calendar screen day open = M.slice (screen * hours + day * 24 + open.from) (open.to - open.from) calendar.free

-- | All or nothing: returns what is in the way.
hold :: Calendar s -> Request -> ST s (Maybe Conflict)
hold calendar request = do
  conflict <- findConflict calendar request
  case conflict of
    Nothing -> Nothing <$ change calendar request (subtract request.share)
    Just _ -> pure conflict

release :: Calendar s -> Request -> ST s ()
release calendar request = change calendar request (+ request.share)

change :: Calendar s -> Request -> (Word8 -> Word8) -> ST s ()
change calendar request update = U.forM_ request.screens $ \screen -> do
  let open = openHours calendar.inventory screen request.daypart
  U.forM_ request.days $ \day -> do
    let free = freeOn calendar screen day open
    U.forM_ (U.enumFromN 0 (M.length free)) (M.modify free update)

findConflict :: Calendar s -> Request -> ST s (Maybe Conflict)
findConflict calendar request = firstJust onScreen (U.toList request.screens)
  where
    onScreen screen = firstJust (onDay screen open) (U.toList request.days)
      where
        open = openHours calendar.inventory screen request.daypart
    onDay screen open day = go 0
      where
        free = freeOn calendar screen day open
        go hour
          | hour == M.length free = pure Nothing
          | otherwise = do
              share <- M.read free hour
              if share < request.share
                then pure (Just (Conflict screen (day * 24 + open.from + hour)))
                else go (hour + 1)

firstJust :: (Monad m) => (a -> m (Maybe b)) -> [a] -> m (Maybe b)
firstJust _ [] = pure Nothing
firstJust try (item : rest) = try item >>= maybe (firstJust try rest) (pure . Just)

-- | The lowest free share so far, and the impressions weighted with the free share.
data Tally = Tally {lowest :: Word8, weighted :: Int}

query :: Calendar s -> Request -> ST s Availability
query calendar request = do
  perScreen <- forM (U.toList request.screens) $ \screen -> do
    let open = openHours calendar.inventory screen request.daypart
    foldM (tallyDay screen open) Tally {lowest = 100, weighted = 0} (U.toList request.days)
  pure
    Availability
      { lowestFree = fromIntegral (foldl' min 100 (map (.lowest) perScreen)),
        freeImpressions = sum (map (.weighted) perScreen) `quot` 100,
        freeScreens = length (filter ((>= request.share) . (.lowest)) perScreen)
      }
  where
    tallyDay screen open tally day = M.ifoldl' (addHour expected) tally (freeOn calendar screen day open)
      where
        firstHour = screen * week + day `rem` 7 * 24 + open.from
        expected = U.slice firstHour (open.to - open.from) calendar.inventory.expected
    addHour expected Tally {lowest, weighted} hour share =
      Tally {lowest = min lowest share, weighted = weighted + expected U.! hour * fromIntegral share}

freeByScreen :: Calendar s -> ST s [Int]
freeByScreen calendar = forM [0 .. screens - 1] $ \screen ->
  M.foldl' (\total share -> total + fromIntegral share) 0 (M.slice (screen * hours) hours calendar.free)

events :: Int
events = 3000

data Day = Day {hash :: Hash, holds :: Seq Request}

runEvent :: Inventory -> Calendar s -> Day -> StateT Rng (ST s) Day
runEvent inventory calendar Day {hash, holds} = do
  kind <- below 10
  if
    | kind < 5 -> do
        request <- drawRequest inventory
        lift $
          hold calendar request >>= \case
            Nothing -> pure $! Day {hash = addInt hash 0, holds = holds |> request}
            Just (Conflict screen hour) -> pure $! Day {hash = foldl' addInt hash [1, screen, hour], holds}
    | kind >= 7 -> do
        request <- drawRequest inventory
        answer <- lift (query calendar request)
        let free = answer.freeImpressions
            numbers = [answer.lowestFree, free, free `shiftR` 32, answer.freeScreens]
        pure $! Day {hash = foldl' addInt hash numbers, holds}
    | null holds -> pure Day {hash, holds}
    | otherwise -> do
        at <- below (length holds)
        lift (release calendar (Seq.index holds at))
        pure $! Day {hash = addInt hash at, holds = swapRemove at holds}

-- | The last item takes the place of the one removed.
swapRemove :: Int -> Seq a -> Seq a
swapRemove at items = Seq.take final (Seq.update at (Seq.index items final) items)
  where
    final = length items - 1

iteration :: Inventory -> Word32 -> Word32
iteration inventory seed = runST $ do
  calendar <- newCalendar inventory
  let start = Day {hash = newHash, holds = Seq.empty}
  day <- evalStateT (foldM (\day _ -> runEvent inventory calendar day) start [1 .. events]) (newRng seed)
  hashValue . foldl' addInt (day.hash `addInt` length day.holds) <$> freeByScreen calendar

main :: IO ()
main = do
  inventory <- prepared makeInventory
  run $ \i -> do
    everything <- opaque inventory
    pure (iteration everything (fromIntegral i))
