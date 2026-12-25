module Main (main) where

import Control.Concurrent (yield)
import Control.Concurrent.Async (async, wait)
import Control.Concurrent.Chan (Chan, newChan, readChan, writeChan)
import Control.Concurrent.QSem (QSem, newQSem, signalQSem, waitQSem)
import Control.Exception (bracket_)
import Control.Monad (foldM, replicateM, replicateM_)
import Control.Monad.State.Strict (evalState)
import Data.Bits (shiftR, xor)
import Data.Vector.Unboxed ((//))
import Data.Vector.Unboxed qualified as U
import Data.Word (Word32)
import Lib

screenCount, permitCount, queueCapacity, collectorCount :: Int
screenCount = 10_000
permitCount = 64
queueCapacity = 128
collectorCount = 16

data Report = Report {screen :: Int, state :: Word32}

-- | A channel, and a semaphore that counts its free places.
data Queue a = Queue {free :: QSem, items :: Chan a}

newQueue :: Int -> IO (Queue a)
newQueue capacity = Queue <$> newQSem capacity <*> newChan

-- | Waits while the queue is full.
put :: Queue a -> a -> IO ()
put queue item = waitQSem queue.free >> writeChan queue.items item

-- | Waits while the queue is empty.
receive :: Queue a -> IO a
receive queue = readChan queue.items <* signalQSem queue.free

mix :: Word32 -> Word32 -> Word32
mix a b = x `xor` (x `shiftR` 15)
  where
    x = (a `xor` b) * 0x9e3779b1

step :: Word32 -> Word32 -> IO Word32
step state word = do
  yield
  pure $! mix state word

probe :: Word32 -> QSem -> Queue (Maybe Report) -> Int -> IO ()
probe base permits queue screen = do
  let start = mix base (fromIntegral screen)
  state <- bracket_ (waitQSem permits) (signalQSem permits) $ foldM step start [0 .. 2 + start `rem` 4]
  put queue (Just Report {screen, state})

computePart :: Word32 -> Word32 -> IO Word32
computePart state part = foldM step (mix state part) [0, 1]

-- | The value of every screen it got a report for, until there are no more.
collect :: Queue (Maybe Report) -> IO [(Int, Word32)]
collect queue = go []
  where
    go outcomes =
      receive queue >>= \case
        Nothing -> pure outcomes
        Just report -> do
          parts <- mapM (async . computePart report.state) [0 .. 3]
          !value <- foldl' mix report.state <$> mapM wait parts
          go ((report.screen, value) : outcomes)

iteration :: Word32 -> IO Word32
iteration seed = do
  let base = evalState nextWord (newRng seed)
  permits <- newQSem permitCount
  queue <- newQueue queueCapacity
  collectors <- replicateM collectorCount (async (collect queue))
  probes <- mapM (async . probe base permits queue) [0 .. screenCount - 1]
  mapM_ wait probes
  -- Closes the queue: every collector takes one of these and ends.
  replicateM_ collectorCount (put queue Nothing)
  outcomes <- mapM wait collectors
  let values = U.replicate screenCount 0 // concat outcomes
  pure (hashValue (U.foldl' add newHash values))

main :: IO ()
main = run (iteration . fromIntegral)
