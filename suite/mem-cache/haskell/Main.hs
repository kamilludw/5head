module Main (main) where

import Control.DeepSeq (NFData)
import Control.Monad (foldM)
import Control.Monad.State.Strict (State, evalState)
import Data.IORef (newIORef, readIORef, writeIORef)
import Data.IntMap.Strict (IntMap)
import Data.IntMap.Strict qualified as IntMap
import Data.Vector.Unboxed (Vector)
import Data.Vector.Unboxed qualified as U
import GHC.Generics (Generic)
import Lib

capacity, keyCount, setupPuts, operations :: Int
capacity = 400_000
keyCount = 1_000_000
setupPuts = 600_000
operations = 100_000

data Profile = Profile {segments :: Vector Int, bidCents :: Int, seenAt :: Int}
  deriving stock (Generic)

data Entry = Entry {profile :: Profile, expiresAt :: Int, usedAt :: Int}
  deriving stock (Generic)

data Cache = Cache
  { entries :: IntMap Entry,
    -- | The keys by the time of their last use. No two operations have the same time.
    byUse :: IntMap Int,
    -- | 'IntMap.size' would count them.
    size :: Int,
    hits :: Int,
    misses :: Int,
    expired :: Int,
    evicted :: Int
  }
  deriving stock (Generic)

instance NFData Profile

instance NFData Entry

instance NFData Cache

emptyCache :: Cache
emptyCache = Cache {entries = IntMap.empty, byUse = IntMap.empty, size = 0, hits = 0, misses = 0, expired = 0, evicted = 0}

get :: Int -> Int -> Cache -> (Maybe Profile, Cache)
get key now cache = case IntMap.lookup key cache.entries of
  Nothing -> (Nothing, cache {misses = cache.misses + 1})
  Just entry
    | entry.expiresAt <= now ->
        let left = remove key entry cache in (Nothing, left {expired = left.expired + 1, misses = left.misses + 1})
    | otherwise -> (Just entry.profile, (use key now entry cache) {hits = cache.hits + 1})

put :: Int -> Int -> Profile -> Int -> Cache -> Cache
put key now profile expiresAt cache = case IntMap.lookup key cache.entries of
  Just old -> use key now Entry {profile, expiresAt, usedAt = old.usedAt} cache
  Nothing -> evictOldest (use key now Entry {profile, expiresAt, usedAt = now} cache {size = cache.size + 1})

-- | Stores the entry as the newest.
use :: Int -> Int -> Entry -> Cache -> Cache
use key now entry cache =
  cache
    { entries = IntMap.insert key entry {usedAt = now} cache.entries,
      byUse = IntMap.insert now key (IntMap.delete entry.usedAt cache.byUse)
    }

evictOldest :: Cache -> Cache
evictOldest cache
  | cache.size > capacity, Just (key, byUse) <- IntMap.minView cache.byUse = cache {entries = IntMap.delete key cache.entries, byUse, size = cache.size - 1, evicted = cache.evicted + 1}
  | otherwise = cache

delete :: Int -> Cache -> Cache
delete key cache = maybe cache (\entry -> remove key entry cache) (IntMap.lookup key cache.entries)

remove :: Int -> Entry -> Cache -> Cache
remove key entry cache =
  cache {entries = IntMap.delete key cache.entries, byUse = IntMap.delete entry.usedAt cache.byUse, size = cache.size - 1}

-- | Removes what has expired among the oldest entries.
sweep :: Int -> Int -> Cache -> Cache
sweep now limit cache = foldl' removeExpired cache (take limit (IntMap.elems cache.byUse))
  where
    removeExpired left key
      | entry.expiresAt <= now = (remove key entry left) {expired = left.expired + 1}
      | otherwise = left
      where
        entry = left.entries IntMap.! key

newestKeys :: Int -> Cache -> [Int]
newestKeys limit cache = take limit (map snd (IntMap.toDescList cache.byUse))

drawKey :: State Rng Int
drawKey = (\u -> truncate (u * u * fromIntegral keyCount)) <$> float

putNew :: Int -> Int -> Cache -> State Rng Cache
putNew key now cache = do
  count <- (2 +) <$> below 4
  segments <- U.replicateM count (below 5000)
  bidCents <- below 2000
  lifetime <- (50_000 +) <$> below 1_000_000
  pure $! put key now Profile {segments, bidCents, seenAt = now} (now + lifetime) cache

setUp :: State Rng Cache
setUp = foldM (\cache now -> drawKey >>= \key -> putNew key now cache) emptyCache [1 .. setupPuts]

data Progress = Progress {cache :: Cache, hash :: Hash}

operate :: Int -> Progress -> Int -> State Rng Progress
operate before Progress {cache, hash} n = do
  key <- drawKey
  kind <- below 20
  done <- perform key kind
  pure $! if n `rem` 10_000 == 0 then Progress {cache = sweep now 5000 done.cache, hash = done.hash} else done
  where
    now = before + n
    perform key kind
      | kind < 14 = case get key now cache of
          (Just profile, used) -> pure Progress {cache = used, hash = hashProfile hash profile}
          (Nothing, missed) -> putInto key missed
      | kind < 19 = putInto key cache
      | otherwise = pure Progress {cache = delete key cache, hash}
    putInto key target = (\filled -> Progress {cache = filled, hash}) <$> putNew key now target

hashProfile :: Hash -> Profile -> Hash
hashProfile hash profile = U.foldl' addInt (hash `addInt` profile.bidCents `addInt` profile.seenAt) profile.segments

iteration :: Int -> Cache -> (Cache, Hash)
iteration i cache = (done.cache, foldl' addInt done.hash (counts ++ newestKeys 1000 done.cache))
  where
    before = setupPuts + i * operations
    done = evalState (foldM (operate before) Progress {cache, hash = newHash} [1 .. operations]) (newRng (fromIntegral i + 100))
    counts = [done.cache.size, done.cache.hits, done.cache.misses, done.cache.expired, done.cache.evicted]

main :: IO ()
main = do
  current <- prepared (evalState setUp (newRng 1)) >>= newIORef
  run $ \i -> do
    (cache, hash) <- iteration i <$> readIORef current
    writeIORef current $! cache
    pure (hashValue hash)
