-- | The log that the patterns go over.
module Log (makeLine) where

import Control.Monad (replicateM)
import Control.Monad.State.Strict (State)
import Data.List (transpose)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Vector (Vector, (!))
import Data.Vector qualified as V
import Lib

levels, currencies, domains, vocabulary :: Vector Text
levels = V.fromList ["DEBUG", "INFO", "WARN", "ERROR"]
currencies = V.fromList ["EUR", "GBP", "SEK"]
domains = V.fromList ["ads.example", "cdn.example.net", "media-hub.example", "play.example.org", "signs.example.com"]
vocabulary =
  V.fromList
    [ "api", "arcade", "assets", "bright", "corner", "creative", "daily", "feed", "harbour", "live",
      "lobby", "market", "metro", "north", "panel", "plan", "report", "screen", "station", "v2"
    ]

pick :: Vector Text -> State Rng Text
pick from = (from !) <$> below (V.length from)

number :: Int -> State Rng Text
number n = T.show <$> below n

-- | Two digits, from the first number up to but not including @first + n@.
twoDigits :: Int -> Int -> State Rng Text
twoDigits first n = T.justifyRight 2 '0' . T.show . (first +) <$> below n

-- | Draws the parts from left to right and puts them where the template has @{}@.
fill :: Text -> [State Rng Text] -> State Rng Text
fill template parts = do
  drawn <- sequence parts
  pure (T.concat (concat (transpose [T.splitOn "{}" template, drawn])))

makeDate, makePage, makeUrl, makeEmail, makePrice, makeIp, makeTag, makeText, makeLine :: State Rng Text
makeDate =
  fill "2026-{}-{}T{}:{}:{}Z" [twoDigits 1 12, twoDigits 1 28, twoDigits 0 24, twoDigits 0 60, twoDigits 0 60]
makePage = do
  scheme <- (\n -> if n == 0 then "http" else "https") <$> below 5
  host <- fill "{}.{}" [pick vocabulary, pick domains]
  count <- (1 +) <$> below 3
  path <- replicateM count (("/" <>) <$> pick vocabulary)
  pure (scheme <> "://" <> host <> T.concat path)
makeUrl = do
  page <- makePage
  count <- (1 +) <$> below 4
  parameters <- replicateM count (fill "{}={}" [pick vocabulary, number 1000])
  pure (page <> "?" <> T.intercalate "&" parameters)
makeEmail = fill "{}{}{}@{}" [pick vocabulary, separator, pick vocabulary, pick domains]
  where
    separator = (\n -> if n == 0 then "." else "+") <$> below 2
makePrice = fill "{} {}.{}" [pick currencies, number 5000, twoDigits 0 100]
makeIp = T.intercalate "." <$> replicateM 4 (number 300)
makeTag = fill "#{}_{}" [pick vocabulary, number 20]
makeText =
  below 8 >>= \case
    0 -> fill "GET {} from {} took {} ms" [makeUrl, makeIp, number 900]
    1 -> fill "bid {} for {} {} {}" [makePrice, makeIp, makeTag, makeTag]
    2 -> fill "mail from {} to {} sent" [makeEmail, makeEmail]
    3 -> fill "invoice {} total {} due {}" [number 100_000, makePrice, makeDate]
    4 -> fill "player {} restarted, version 4.{}.{} build {}" [makeIp, number 20, number 100, number 10_000]
    5 -> fill "redirect {} to {}" [makePage, makeUrl]
    6 -> fill "skipped #{}, not a price: EUR {}, not an address: {}@ or 1.2.3" [number 100, number 500, number 1000]
    _ -> fill "queue has {} entries, {} screens are waiting" [number 5000, number 300]
makeLine = fill "{} {} {}\n" [makeDate, pick levels, makeText]
