module Main (main) where

import Control.DeepSeq (NFData)
import Control.Monad (replicateM, unless)
import Control.Monad.ST (ST, runST)
import Control.Monad.State.Strict (State, evalState)
import Data.HashMap.Strict (HashMap)
import Data.HashMap.Strict qualified as HashMap
import Data.IntMap.Strict (IntMap)
import Data.IntMap.Strict qualified as IntMap
import Data.List (sortOn)
import Data.Maybe (isJust)
import Data.Ord (comparing)
import Data.Text (Text)
import Data.Vector (Vector, (!))
import Data.Vector qualified as V
import Data.Vector.Algorithms.Intro qualified as Intro
import Data.Vector.Mutable qualified as VM
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable (MVector)
import Data.Vector.Unboxed.Mutable qualified as M
import Data.Word (Word32)
import GHC.Generics (Generic)
import Lib
import Lib.Pool (Screen (..), makePool)

-- --- Setup

-- | All times are in seconds since midnight.
data Booking = Booking {id :: Int, screen :: Text, creative :: Int, at :: Int, priceCents :: Int}
  deriving stock (Generic)

data Proof = Proof {id :: Int, screen :: Text, creative :: Int, at :: Int, receivedAt :: Int}
  deriving stock (Generic)

data Day = Day {bookings :: Vector Booking, proofs :: Vector Proof}
  deriving stock (Generic)

instance NFData Booking

instance NFData Proof

instance NFData Day

-- | How far a play may be from its booking, in seconds.
tolerance :: Int
tolerance = 90

data Player = Player {clockError :: Int, sendsBatches :: Bool, rotation :: U.Vector Int}

drawPlayer :: State Rng Player
drawPlayer = do
  isOff <- (== 0) <$> below 10
  clockError <- if isOff then subtract 60 <$> below 121 else pure 0
  sendsBatches <- (== 0) <$> below 20
  rotation <- U.replicateM 12 (below 2000)
  pure Player {clockError, sendsBatches, rotation}

pickCreative :: Player -> State Rng Int
pickCreative player = (player.rotation U.!) <$> below 12

-- | When a booking really plays, if it does.
drawPlay :: Int -> State Rng (Maybe Int)
drawPlay at = do
  fate <- below 100
  if fate < 4
    then pure Nothing
    else Just <$> if fate < 9 then (\n -> at + tolerance + 1 + n) <$> below 2700 else (\n -> at + n - 20) <$> below 61

-- | A booking with the proofs that come of it, all still without their numbers.
type Slot = (Int -> Booking, [Int -> Proof])

drawProof :: Screen -> Player -> Int -> Int -> State Rng (Int -> Proof)
drawProof screen player creative playedAt = do
  delay <- below (if player.sendsBatches then 14_400 else 120)
  let at = playedAt + player.clockError
  pure (\number -> Proof {id = number, screen = screen.code, creative, at, receivedAt = playedAt + delay})

drawSlots :: Screen -> State Rng [Slot]
drawSlots screen = do
  player <- drawPlayer
  start <- below 30
  slotsFrom player (screen.openHour * 3600 + start)
  where
    slotsFrom player at
      | at >= screen.closeHour * 3600 = pure []
      | otherwise = do
          creative <- pickCreative player
          seconds <- (([10, 15, 20, 30] :: [Int]) !!) <$> below 4
          priceCents <- (20 +) <$> below 180
          played <- drawPlay at >>= maybe (pure []) (proveTwice player creative)
          isExtra <- (== 0) <$> below 60
          unbooked <- if isExtra then proveUnbooked player at else pure []
          gap <- below 60
          let book number = Booking {id = number, screen = screen.code, creative, at, priceCents}
          ((book, played ++ unbooked) :) <$> slotsFrom player (at + seconds + gap)
    proveTwice player creative playedAt = do
      proof <- drawProof screen player creative playedAt
      isRepeated <- (== 0) <$> below 100
      (proof :) <$> if isRepeated then replicateM 1 (drawProof screen player creative playedAt) else pure []
    proveUnbooked player at = do
      creative <- pickCreative player
      playedAt <- (at +) <$> below 60
      replicateM 1 (drawProof screen player creative playedAt)

-- | The bookings by time, the proofs by the time received.
simulateDay :: Day
simulateDay =
  Day
    { bookings = sortedOn (\b -> (b.at, b.id)) (numbered (map fst slots)),
      proofs = sortedOn (\p -> (p.receivedAt, p.id)) (numbered (concatMap snd slots))
    }
  where
    slots = concat (evalState (mapM drawSlots (V.toList (makePool 250 12))) (newRng 77))
    numbered make = V.fromList (zipWith ($) make [1 ..])
    sortedOn key = V.modify (Intro.sortBy (comparing key))

-- --- Matching

-- | How late a play may be to count at all, in seconds.
latest :: Int
latest = 1800

-- | What one screen booked and proved.
data ScreenDay = ScreenDay {booked :: [Booking], proved :: [Proof]}

-- | Both lists of a screen keep their order.
groupByScreen :: Vector Booking -> Vector Proof -> HashMap Text ScreenDay
groupByScreen bookings = V.foldr' addProof (V.foldr' addBooking HashMap.empty bookings)
  where
    addBooking booking =
      HashMap.insertWith
        (\_ day -> ScreenDay {booked = booking : day.booked, proved = day.proved})
        booking.screen
        ScreenDay {booked = [booking], proved = []}
    addProof proof =
      HashMap.insertWith
        (\_ day -> ScreenDay {booked = day.booked, proved = proof : day.proved})
        proof.screen
        ScreenDay {booked = [], proved = [proof]}

-- | The proof that each booking claims, and which proofs are taken.
claimProofs :: Vector Booking -> Vector Proof -> (Vector (Maybe Proof), U.Vector Bool)
claimProofs bookings proofs = runST $ do
  claimed <- VM.replicate (V.length bookings) Nothing
  taken <- M.replicate (V.length proofs) False
  claimWithin bookings proofs claimed taken (-tolerance) tolerance
  claimWithin bookings proofs claimed taken (tolerance + 1) latest
  (,) <$> V.freeze claimed <*> U.freeze taken

-- | Every booking still without a proof takes the first free one played @least@ to @most@ seconds after its time.
claimWithin ::
  Vector Booking -> Vector Proof -> VM.MVector s (Maybe Proof) -> MVector s Bool -> Int -> Int -> ST s ()
claimWithin bookings proofs claimed taken least most = V.ifoldM'_ claim 0 bookings
  where
    claim from n booking = do
      isDone <- isJust <$> VM.read claimed n
      unless isDone (firstFree booking start >>= VM.write claimed n)
      pure start
      where
        start = until (\at -> at == V.length proofs || (proofs ! at).at >= booking.at + least) (+ 1) from
    firstFree booking n
      | n == V.length proofs = pure Nothing
      | proof.at > booking.at + most = pure Nothing
      | proof.creative /= booking.creative = firstFree booking (n + 1)
      | otherwise = do
          isTaken <- M.read taken n
          if isTaken then firstFree booking (n + 1) else Just proof <$ M.write taken n True
      where
        proof = proofs ! n

-- | Numbers of plays and sums of cents, for a screen or a campaign.
data Totals = Totals
  { matched :: Int,
    late :: Int,
    missing :: Int,
    bookedCents :: Int,
    billedCents :: Int,
    -- | Over the matched plays, in seconds.
    drift :: Int
  }

instance Semigroup Totals where
  a <> b =
    Totals
      { matched = a.matched + b.matched,
        late = a.late + b.late,
        missing = a.missing + b.missing,
        bookedCents = a.bookedCents + b.bookedCents,
        billedCents = a.billedCents + b.billedCents,
        drift = a.drift + b.drift
      }

instance Monoid Totals where
  mempty = Totals {matched = 0, late = 0, missing = 0, bookedCents = 0, billedCents = 0, drift = 0}

settle :: Booking -> Maybe Proof -> Totals
settle booking = \case
  Nothing -> Totals {matched = 0, late = 0, missing = 1, bookedCents = price, billedCents = 0, drift = 0}
  Just proof
    | drift > tolerance ->
        Totals {matched = 0, late = 1, missing = 0, bookedCents = price, billedCents = price `quot` 2, drift = 0}
    | otherwise -> Totals {matched = 1, late = 0, missing = 0, bookedCents = price, billedCents = price, drift}
    where
      drift = proof.at - booking.at
  where
    price = booking.priceCents

data ScreenReport = ScreenReport {totals :: Totals, missingIds :: [Int], extraIds :: [Int]}

-- | Also adds the screen's bookings to their campaigns.
reconcile :: IntMap Totals -> ScreenDay -> (IntMap Totals, ScreenReport)
reconcile campaigns day = (V.foldl' addToCampaign campaigns settled, ScreenReport {totals, missingIds, extraIds})
  where
    bookings = V.fromList day.booked
    proofs = V.modify (Intro.sortBy (comparing (\p -> (p.at, p.id)))) (V.fromList day.proved)
    (claimed, taken) = claimProofs bookings proofs
    settled = V.zipWith (\booking proof -> (booking, settle booking proof)) bookings claimed
    addToCampaign sums (booking, result) = IntMap.insertWith (<>) (booking.creative `quot` 10) result sums
    totals = V.foldl' (\sums (_, result) -> sums <> result) mempty settled
    missingIds = [booking.id | (booking, Nothing) <- zip day.booked (V.toList claimed)]
    extraIds = [proof.id | (proof, False) <- zip (V.toList proofs) (U.toList taken)]

hashScreen :: Hash -> Text -> ScreenReport -> Hash
hashScreen hash code ScreenReport {totals, missingIds, extraIds} =
  foldl' addInt (foldl' addInt (hash `addString` code) numbers `addFloat` meanDrift) (missingIds ++ extraIds)
  where
    numbers = [totals.matched, totals.late, totals.missing, length extraIds, totals.billedCents]
    meanDrift = if totals.matched == 0 then 0 else fromIntegral totals.drift / fromIntegral totals.matched

hashCampaign :: Hash -> (Int, Totals) -> Hash
hashCampaign hash (campaign, sums) =
  foldl' addInt hash [campaign, sums.matched, sums.late, sums.missing, sums.bookedCents, sums.billedCents]

iteration :: Day -> Word32 -> Word32
iteration day seed = hashValue (foldl' hashCampaign screensHash (IntMap.toAscList campaigns))
  where
    asOf = 36_000 + evalState (below 57_600) (newRng seed)
    bookings = V.takeWhile (\booking -> booking.at <= asOf) day.bookings
    proofs = V.takeWhile (\proof -> proof.receivedAt <= asOf) day.proofs
    screens = sortOn fst (HashMap.toList (groupByScreen bookings proofs))
    (screensHash, campaigns) = foldl' addScreen (newHash, IntMap.empty) screens
    addScreen (hash, sums) (code, screenDay) = case reconcile sums screenDay of
      (!nextSums, report) -> let !hashed = hashScreen hash code report in (hashed, nextSums)

main :: IO ()
main = do
  day <- prepared simulateDay
  run $ \i -> do
    wholeDay <- opaque day
    pure (iteration wholeDay (fromIntegral i))
