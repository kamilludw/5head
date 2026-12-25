module Main (main) where

import Control.DeepSeq (NFData)
import Control.Monad (forM, replicateM, replicateM_)
import Control.Monad.ST (runST)
import Control.Monad.State.Strict (State, evalState, evalStateT, lift)
import Data.Bits (countLeadingZeros, countTrailingZeros, popCount, shiftL, shiftR, xor, (.&.), (.|.))
import Data.Vector (Vector, (!))
import Data.Vector qualified as V
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable qualified as M
import Data.Word (Word32, Word8)
import GHC.Generics (Generic)
import Lib
import Lib.Math (ln)
import Lib.Pool (Screen (..), makePool)

audience, bitmapWords, registerBits, registers, maxRank, topFrequency :: Int
audience = 200_000
bitmapWords = audience `quot` 32
registerBits = 12
registers = 1 `shiftL` registerBits
maxRank = 32 - registerBits + 1
topFrequency = 10

-- | HyperLogLog's bias correction, @0.7213 / (1 + 1.079 / registers)@.
alpha :: Double
alpha = 0.7211100396160289

-- | Who saw one screen: exactly, and as a sketch.
data Panel = Panel {viewers :: U.Vector Word32, sketch :: U.Vector Word8}
  deriving stock (Generic)

instance NFData Panel

-- | The murmur3 finaliser.
mix :: Word32 -> Word32
mix h0 = h2 `xor` (h2 `shiftR` 16)
  where
    h1 = (h0 `xor` (h0 `shiftR` 16)) * 0x85ebca6b
    h2 = (h1 `xor` (h1 `shiftR` 13)) * 0xc2b2ae35

makePanel :: Screen -> Panel
makePanel screen = runST $ do
  viewers <- M.replicate bitmapWords 0
  sketch <- M.replicate registers 0
  flip evalStateT (newRng (fromIntegral screen.id)) $ replicateM_ (screen.weeklyImpressions `quot` 4) $ do
    u <- float
    let person = truncate (u * u * fromIntegral audience) :: Int
        hash = mix (fromIntegral person + 1)
        register = fromIntegral (hash `shiftR` (32 - registerBits))
        -- The guard bit ends the run of zeros where the hash does.
        rank = countLeadingZeros ((hash `shiftL` registerBits) .|. (1 `shiftL` (registerBits - 1))) + 1
    lift (M.modify viewers (.|. (1 `shiftL` (person `rem` 32))) (person `quot` 32))
    lift (M.modify sketch (max (fromIntegral rank)) register)
  Panel <$> U.freeze viewers <*> U.freeze sketch

-- | The exact reach after each screen of the plan.
reachCurve :: [Panel] -> [Int]
reachCurve plan = runST $ do
  union <- M.replicate bitmapWords 0
  let addViewers reach n viewers = do
        seen <- (viewers .|.) <$> M.read union n
        M.write union n seen
        pure $! reach + popCount seen
  forM plan $ \panel -> U.ifoldM' addViewers 0 panel.viewers

-- | How many people saw the plan once, twice, and so on; the last entry is 'topFrequency' or more.
frequencies :: [Panel] -> U.Vector Int
frequencies plan = U.tail (U.accumulate (+) (U.replicate (topFrequency + 1) 0) (U.map entry contacts))
  where
    entry n = (min topFrequency (fromIntegral n), 1)
    contacts = U.create $ do
      counts <- M.replicate audience (0 :: Word8)
      let countAll n word
            | word == 0 = pure ()
            | otherwise = do
                M.modify counts (+ 1) (n * 32 + countTrailingZeros word)
                countAll n (word .&. (word - 1))
      mapM_ (U.imapM_ countAll . (.viewers)) plan
      pure counts

inversePowers :: U.Vector Double
inversePowers = U.generate (maxRank + 1) (\rank -> 1 / fromIntegral ((1 :: Int) `shiftL` rank))

estimateReach :: [Panel] -> Double
estimateReach plan
  | estimate <= 2.5 * m && zeros > 0 = m * ln (m / fromIntegral zeros)
  | otherwise = estimate
  where
    union = foldl' (\highest panel -> U.zipWith max highest panel.sketch) (U.replicate registers 0) plan
    zeros = U.length (U.filter (== 0) union)
    m = fromIntegral registers
    estimate = alpha * m * m / U.sum (U.map ((inversePowers U.!) . fromIntegral) union)

drawPlan :: Vector Panel -> State Rng [Panel]
drawPlan panels = do
  size <- (6 +) <$> below 15
  map (panels !) . reverse <$> choose size []
  where
    choose :: Int -> [Int] -> State Rng [Int]
    choose 0 chosen = pure chosen
    choose missing chosen = do
      screen <- below (V.length panels)
      if screen `elem` chosen then choose missing chosen else choose (missing - 1) (screen : chosen)

hashPlan :: Hash -> [Panel] -> Hash
hashPlan hash plan =
  U.foldl' addInt (foldl' addInt hash (reachCurve plan)) (frequencies plan) `addFloat` estimateReach plan

iteration :: Vector Panel -> Word32 -> Word32
iteration panels seed = hashValue (foldl' hashPlan newHash plans)
  where
    plans = evalState (replicateM 24 (drawPlan panels)) (newRng seed)

main :: IO ()
main = do
  panels <- prepared (V.map makePanel (makePool 400 2))
  run $ \i -> do
    everyone <- opaque panels
    pure (iteration everyone (fromIntegral i))
