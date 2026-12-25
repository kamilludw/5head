module Main (main) where

import Control.Exception (evaluate)
import Control.Monad (replicateM)
import Control.Monad.State.Strict (evalState)
import Data.Array ((!))
import Data.ByteString (ByteString)
import Data.ByteString qualified as B
import Data.ByteString.Char8 qualified as BC
import Data.Char (digitToInt)
import Data.HashMap.Strict (HashMap)
import Data.HashMap.Strict qualified as HashMap
import Data.List (partition, sortOn)
import Data.Text.Encoding (encodeUtf8)
import Data.Vector.Unboxed qualified as U
import Lib
import Log (makeLine)
import Text.Regex.TDFA (Regex, makeRegex, match, matchAll)

logLines, linesPerRound :: Int
logLines = 40_000
linesPerRound = 13_000

data Patterns = Patterns {date :: Regex, url :: Regex, email :: Regex, price :: Regex, ip :: Regex, tag :: Regex}

patterns :: Patterns
patterns =
  Patterns
    { date = regex "([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2})Z",
      url = regex "(https?)://([a-z0-9.-]+)(/[a-z0-9/_-]*)\\?([a-z0-9=&_-]+)",
      -- POSIX has no group that isn't captured; nobody reads the third.
      email = regex "([a-z0-9._+-]+)@([a-z0-9-]+(\\.[a-z0-9-]+)+)",
      price = regex "(EUR|GBP|SEK) ([0-9]+)\\.([0-9]{2})",
      ip = regex "\\b([0-9]{1,3})\\.([0-9]{1,3})\\.([0-9]{1,3})\\.([0-9]{1,3})\\b",
      tag = regex "#([a-z][a-z0-9_]*)"
    }
  where
    regex :: ByteString -> Regex
    regex = makeRegex

-- | Every match as its whole text followed by its groups.
matches :: Regex -> ByteString -> [[ByteString]]
matches = match

toInt :: ByteString -> Int
toInt = BC.foldl' (\n digit -> n * 10 + digitToInt digit) 0

sorted :: HashMap ByteString a -> [(ByteString, a)]
sorted = sortOn fst . HashMap.toList

-- | How often each occurs. The text is ASCII, so hashing its bytes is hashing its characters.
hashCounts :: Hash -> [ByteString] -> Hash
hashCounts hash keys = foldl' (\h (key, count) -> h `addBytes` key `addInt` count) hash (sorted counts)
  where
    counts = HashMap.fromListWith (+) [(key, 1) | key <- keys]

scanDates :: Regex -> ByteString -> Hash -> Hash
scanDates regex text hash = U.foldl' addInt hash months `addInt` sum (map snd dates)
  where
    dates =
      [ (toInt month - 1, toInt hour * 3600 + toInt minute * 60 + toInt second)
      | [_, _, month, _, hour, minute, second] <- matches regex text
      ]
    months = U.accum (+) (U.replicate 12 0) [(month, 1) | (month, _) <- dates]

data HostUse = HostUse {found :: Int, parameters :: Int, pathBytes :: Int}

instance Semigroup HostUse where
  HostUse a b c <> HostUse d e f = HostUse (a + d) (b + e) (c + f)

scanUrls :: Regex -> ByteString -> Hash -> Hash
scanUrls regex text hash = foldl' hashHost hash (sorted hosts) `addInt` length (filter (== "https") schemes)
  where
    urls = matches regex text
    schemes = [scheme | _ : scheme : _ <- urls]
    hosts =
      HashMap.fromListWith
        (<>)
        [(host, HostUse 1 (length (BC.split '&' query)) (B.length path)) | [_, _, host, path, query] <- urls]
    hashHost h (host, use) = foldl' addInt (addBytes h host) [use.found, use.parameters, use.pathBytes]

scanEmails :: Regex -> ByteString -> Hash -> Hash
scanEmails regex text hash = hashCounts hash (map snd emails) `addInt` sum (map (B.length . fst) emails)
  where
    emails = [(name, domain) | _ : name : domain : _ <- matches regex text]

data Spend = Spend {found :: Int, cents :: Int}

instance Semigroup Spend where
  Spend a b <> Spend c d = Spend (a + c) (b + d)

scanPrices :: Regex -> ByteString -> Hash -> Hash
scanPrices regex text hash = foldl' hashSpend hash (sorted currencies)
  where
    currencies =
      HashMap.fromListWith
        (<>)
        [(currency, Spend 1 (toInt whole * 100 + toInt cents)) | [_, currency, whole, cents] <- matches regex text]
    hashSpend h (currency, spend) = h `addBytes` currency `addInt` spend.found `addInt` spend.cents

scanIps :: Regex -> ByteString -> Hash -> Hash
scanIps regex text hash = foldl' addInt hash (map address good) `addInt` length bad
  where
    (good, bad) = partition (all (< 256)) [map toInt numbers | _ : numbers <- matches regex text]
    address = foldl' (\high low -> high * 256 + low) 0

scanTags :: Regex -> ByteString -> Hash -> Hash
scanTags regex text hash = hashCounts hash [tag | [_, tag] <- matches regex text]

-- | Replaces every address with @***\@@ and its domain.
maskEmails :: Regex -> ByteString -> ByteString
maskEmails regex text = B.concat (from 0 (matchAll regex text))
  where
    from at [] = [B.drop at text]
    from at (groups : rest) = slice (at, start - at) : "***@" : slice (groups ! 2) : from (start + size) rest
      where
        (start, size) = groups ! 0
    slice (at, size) = B.take size (B.drop at text)

scan :: Patterns -> ByteString -> Hash
scan p text =
  scanTags p.tag text
    . scanIps p.ip text
    . scanPrices p.price text
    . scanEmails p.email text
    . scanUrls p.url text
    . scanDates p.date text
    $ newHash

main :: IO ()
main = do
  compiled <- evaluate patterns
  logged <- prepared (evalState (replicateM logLines (encodeUtf8 <$> makeLine)) (newRng 1))
  (everything, starts) <- prepared (B.concat logged, U.fromList (scanl (+) 0 (map B.length logged)))
  run $ \i -> do
    let first = evalState (below (logLines - linesPerRound + 1)) (newRng (fromIntegral i))
        start = starts U.! first
        text = B.take (starts U.! (first + linesPerRound) - start) (B.drop start everything)
    hash <- evaluate (scan compiled text)
    -- Opaque, or GHC may use the matches of the scan again.
    masked <- maskEmails compiled.email <$> opaque text
    pure (hashValue (if i `rem` 8 == 7 then addBytes hash masked else addInt hash (B.length masked)))
