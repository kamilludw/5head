module Main (main) where

import Control.Monad (foldM, forM, forM_, replicateM, when)
import Control.Monad.ST (ST, runST)
import Control.Monad.State.Strict (StateT, evalStateT)
import Control.Monad.Trans.Class (lift)
import Data.IntSet (IntSet)
import Data.IntSet qualified as IntSet
import Data.List (nub, sortOn)
import Data.Ord (Down (..))
import Data.Vector.Strict (Vector, (!))
import Data.Vector.Strict qualified as V
import Data.Vector.Strict.Mutable qualified as Boxed
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable (STVector)
import Data.Vector.Unboxed.Mutable qualified as M
import Data.Word (Word32)
import Lib

graphCount, jobCount, workerCount, failureCount, longestJob, reach, coolDown :: Int
graphCount = 4
jobCount = 3_000
workerCount = 16
failureCount = 12
longestJob = 60
reach = 200
coolDown = 5

data Job = Job {duration :: Int, dependencies :: U.Vector Int, successors :: U.Vector Int}

drawJobs :: StateT Rng (ST s) (Vector Job)
drawJobs = do
  durations <- U.replicateM jobCount ((1 +) <$> below longestJob)
  shuffled <- U.thaw (U.enumFromN 0 jobCount)
  forM_ [jobCount - 1, jobCount - 2 .. 1] $ \k -> below (k + 1) >>= M.swap shuffled k
  order <- U.freeze shuffled
  -- The jobs in random order, each with its dependencies.
  drawn <- mapM (drawDependencies order) [1 .. jobCount - 1]
  let none = V.replicate jobCount []
      dependencies = none V.// drawn
      -- Built from the back, because each goes to the front of a list.
      successors = V.accum (flip (:)) none (reverse [(dependency, job) | (job, some) <- drawn, dependency <- some])
      makeJob k duration =
        Job {duration, dependencies = U.fromList (dependencies ! k), successors = U.fromList (successors ! k)}
  pure (V.imap makeJob (V.convert durations))

drawDependencies :: (Monad m) => U.Vector Int -> Int -> StateT Rng m (Int, [Int])
drawDependencies order k = do
  count <- below 5
  picked <- replicateM count ((\n -> order U.! (k - 1 - n)) <$> below (min k reach))
  pure (order U.! k, nub picked)

countDependencies :: Vector Job -> U.Vector Int
countDependencies jobs = U.generate (V.length jobs) (\job -> U.length (jobs ! job).dependencies)

topologicalOrder :: Vector Job -> U.Vector Int
topologicalOrder jobs = U.create $ do
  missing <- U.thaw counts
  order <- M.new (V.length jobs)
  -- The queue is the part of the order from the first index to the second.
  let go next end = when (next < end) $ do
        job <- M.read order next
        U.foldM' take' end (jobs ! job).successors >>= go (next + 1)
      take' end successor = do
        left <- subtract 1 <$> M.read missing successor
        M.write missing successor left
        if left == 0 then (end + 1) <$ M.write order end successor else pure end
  U.imapM_ (M.write order) free
  go 0 (U.length free)
  pure order
  where
    counts = countDependencies jobs
    free = U.elemIndices 0 counts

-- | For each job, the longest path from its start to the end of the graph.
rankJobs :: Vector Job -> U.Vector Int
rankJobs jobs = U.create $ do
  ranks <- M.replicate (V.length jobs) 0
  U.forM_ (U.reverse (topologicalOrder jobs)) $ \number -> do
    let job = jobs ! number
    longest <- U.foldM' (\most successor -> max most <$> M.read ranks successor) 0 job.successors
    M.write ranks number (job.duration + longest)
  pure ranks

-- | The highest rank first, then the lowest number.
type Priority = (Down Int, Int)

priorityOf :: U.Vector Int -> Int -> Priority
priorityOf ranks job = (Down (ranks U.! job), job)

criticalPath :: Vector Job -> U.Vector Int -> [Int]
criticalPath jobs ranks = go (U.enumFromN 0 (V.length jobs))
  where
    go candidates
      | U.null candidates = []
      | otherwise = next : go (jobs ! next).successors
      where
        next = U.minimumOn (priorityOf ranks) candidates

data Slot = Slot
  { start :: Int,
    end :: Int,
    -- | Nothing for the lost run of a job that failed.
    job :: Maybe Int
  }

-- | Where each job runs, and the slots of each worker by time.
data Plan s = Plan
  { workers :: STVector s Int,
    starts :: STVector s Int,
    ends :: STVector s Int,
    timelines :: Boxed.STVector s (Vector Slot)
  }

planLength :: Plan s -> ST s Int
planLength plan = M.foldl' max 0 plan.ends

-- | A binary heap with the least item on top, in the first places of a buffer that is large enough.
data Heap s a = Heap {items :: STVector s a, size :: Int}

emptyHeap :: (U.Unbox a) => Int -> ST s (Heap s a)
emptyHeap capacity = (\items -> Heap {items, size = 0}) <$> M.new capacity

top :: (U.Unbox a) => Heap s a -> ST s (Maybe a)
top heap = if heap.size == 0 then pure Nothing else Just <$> M.read heap.items 0

push :: (Ord a, U.Unbox a) => Heap s a -> a -> ST s (Heap s a)
push Heap {items, size} item = Heap {items, size = size + 1} <$ rise size
  where
    rise 0 = M.write items 0 item
    rise at = do
      let parent = (at - 1) `quot` 2
      above <- M.read items parent
      if item < above then M.write items at above >> rise parent else M.write items at item

-- | The heap must not be empty.
dropTop :: (Ord a, U.Unbox a) => Heap s a -> ST s (Heap s a)
dropTop Heap {items, size} = do
  M.read items left >>= sink 0
  pure Heap {items, size = left}
  where
    left = size - 1
    sink at item
      | child >= left = M.write items at item
      | otherwise = do
          one <- M.read items child
          other <- if child + 1 < left then M.read items (child + 1) else pure one
          let (lower, least) = if other < one then (child + 1, other) else (child, one)
          if least < item then M.write items at least >> sink lower item else M.write items at item
      where
        child = 2 * at + 1

-- | List scheduling.
planAll :: Vector Job -> U.Vector Int -> ST s (Plan s)
planAll jobs ranks = do
  missing <- U.thaw counts
  workers <- M.new jobCount
  starts <- M.new jobCount
  ends <- M.new jobCount
  -- What has run so far is a list of workers and slots, the last one first.
  let startReady now ready running free ran = do
        nextReady <- top ready
        nextFree <- top free
        case (nextReady, nextFree) of
          (Just (_, number), Just worker) -> do
            let end = now + (jobs ! number).duration
                !slot = Slot {start = now, end, job = Just number}
            M.write workers number worker
            M.write starts number now
            M.write ends number end
            otherReady <- dropTop ready
            otherFree <- dropTop free
            moreRunning <- push running (end, worker, number)
            startReady now otherReady moreRunning otherFree ((worker, slot) : ran)
          _ ->
            top running >>= \case
              Nothing -> pure ran
              Just (end, _, _) -> finishJobs end ready running free ran
      finishJobs now ready running free ran =
        top running >>= \case
          Just (end, worker, number) | end == now -> do
            otherRunning <- dropTop running
            moreFree <- push free worker
            moreReady <- U.foldM' release ready (jobs ! number).successors
            finishJobs now moreReady otherRunning moreFree ran
          _ -> startReady now ready running free ran
      release ready successor = do
        left <- subtract 1 <$> M.read missing successor
        M.write missing successor left
        if left == 0 then push ready (priorityOf ranks successor) else pure ready
  noneReady <- emptyHeap jobCount
  independent <- U.foldM' push noneReady (U.map (priorityOf ranks) (U.elemIndices 0 counts))
  noneRunning <- emptyHeap workerCount
  noneFree <- emptyHeap workerCount
  allFree <- foldM push noneFree [0 .. workerCount - 1]
  slots <- startReady 0 independent noneRunning allFree []
  timelines <- V.thaw (V.map V.fromList (V.accum (flip (:)) (V.replicate workerCount []) slots))
  pure Plan {workers, starts, ends, timelines}
  where
    counts = countDependencies jobs

-- | Fails what the worker runs now. Returns that job, and how many were planned again.
failWorker :: Vector Job -> U.Vector Int -> Plan s -> Int -> Int -> ST s (Maybe (Int, Int))
failWorker jobs ranks plan now worker = do
  slots <- Boxed.read plan.timelines worker
  case V.findIndex (\slot -> slot.start <= now && now < slot.end) slots of
    Just at | Slot {start, job = Just failed} <- slots ! at -> do
      let leaving = withDependants jobs failed
          stays slot = maybe True (`IntSet.notMember` leaving) slot.job
      Boxed.write plan.timelines worker (slots V.// [(at, Slot {start, end = now, job = Nothing})])
      forM_ [0 .. workerCount - 1] (Boxed.modify plan.timelines (V.filter stays))
      -- A job ranks above all that depends on it, so its own dependencies are always placed first.
      forM_ (sortOn (priorityOf ranks) (IntSet.toList leaving)) $ \number ->
        placeInGap jobs plan (if number == failed then now + coolDown else now) number
      pure (Just (failed, IntSet.size leaving))
    _ -> pure Nothing

withDependants :: Vector Job -> Int -> IntSet
withDependants jobs number = go (IntSet.singleton number) [number]
  where
    go seen [] = seen
    go seen (next : others) = go (IntSet.union seen (IntSet.fromList new)) (new ++ others)
      where
        new = filter (`IntSet.notMember` seen) (U.toList (jobs ! next).successors)

placeInGap :: Vector Job -> Plan s -> Int -> Int -> ST s ()
placeInGap jobs plan notBefore number = do
  let Job {duration, dependencies} = jobs ! number
  earliest <- U.foldM' (\latest dependency -> max latest <$> M.read plan.ends dependency) notBefore dependencies
  gaps <- forM [0 .. workerCount - 1] $ \worker -> do
    (start, at) <- findGap earliest duration <$> Boxed.read plan.timelines worker
    pure (start, worker, at)
  let (start, worker, at) = minimum gaps
      end = start + duration
      slot = Slot {start, end, job = Just number}
  Boxed.modify plan.timelines (\slots -> V.concat [V.take at slots, V.singleton slot, V.drop at slots]) worker
  M.write plan.workers number worker
  M.write plan.starts number start
  M.write plan.ends number end

-- | When the first gap that is long enough starts, and how many slots are before it.
findGap :: Int -> Int -> Vector Slot -> (Int, Int)
findGap earliest duration slots = go earliest (search 0 (V.length slots))
  where
    go start at
      | at < V.length slots && slot.start < start + duration = go slot.end (at + 1)
      | otherwise = (start, at)
      where
        slot = slots ! at
    -- The first slot that ends after the earliest start.
    search from to
      | from == to = from
      | (slots ! middle).end <= earliest = search (middle + 1) to
      | otherwise = search from middle
      where
        middle = (from + to) `quot` 2

hashPlacements :: Hash -> Plan s -> ST s Hash
hashPlacements hash plan = foldM hashPlacement hash [0 .. jobCount - 1]
  where
    hashPlacement before number = do
      worker <- M.read plan.workers number
      start <- M.read plan.starts number
      pure $! before `addInt` worker `addInt` start

-- | Plans one graph, and again after each failure.
hashGraph :: Hash -> StateT Rng (ST s) Hash
hashGraph hash = do
  jobs <- drawJobs
  let ranks = rankJobs jobs
      path = criticalPath jobs ranks
  plan <- lift (planAll jobs ranks)
  firstLength <- lift (planLength plan)
  planned <- lift (hashPlacements (foldl' addInt hash (U.maximum ranks : path ++ [firstLength])) plan)
  let failNext (earlier, before) _ = do
        now <- (earlier + 1 +) <$> below (firstLength `quot` failureCount)
        worker <- below workerCount
        lift (failWorker jobs ranks plan now worker) >>= \case
          Nothing -> pure (now, addInt before 0)
          Just (failed, count) -> do
            newLength <- lift (planLength plan)
            pure (now, before `addInt` count `addInt` failed `addInt` newLength)
  (_, replanned) <- foldM failNext (0, planned) [1 .. failureCount]
  lift (hashPlacements replanned plan)

iteration :: Word32 -> Word32
iteration seed = runST (hashValue <$> evalStateT graphs (newRng seed))
  where
    graphs :: StateT Rng (ST s) Hash
    graphs = foldM (\hash _ -> hashGraph hash) newHash [1 .. graphCount]

main :: IO ()
main = run (pure . iteration . fromIntegral)
