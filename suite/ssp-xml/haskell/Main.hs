{-# LANGUAGE MultiWayIf #-}

module Main (main) where

import Ad
import Control.Monad (mapAndUnzipM, replicateM)
import Control.Monad.State.Strict (State, evalState)
import Data.HashMap.Strict (HashMap)
import Data.HashMap.Strict qualified as HashMap
import Data.List (minimumBy)
import Data.Ord (Down (..), comparing)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Vector (Vector, (!))
import Data.Vector qualified as V
import Data.Word (Word32)
import Lib
import Lib.Pool (Screen (..), makePool)
import Numeric (showHex)
import Xml (Fault, Style (..), XmlError (..))

chainCount, poolSize, maxWrappers :: Int
chainCount = 1000
poolSize = 2000
maxWrappers = 5

systems, titles, advertisers, events, types :: Vector Text
systems = V.fromList ["Ad Relay", "Bits & Bids", "Réseau d'écrans", "Open <Screen> Exchange"]
titles =
  V.fromList
    [ "Summer \"sale\": 20% off",
      "Café & bar",
      "Nybagt brød <hver dag>",
      "L'été arrive",
      "Kaffee für 2 €",
      "Grand opening 🎉 on Friday",
      "Winter tyres",
      "Zażółć gęślą jaźń"
    ]
advertisers = V.fromList ["Bakery", "Corner Café", "Møbler & Lys", "Tyres > Wheels", "City Zoo", "Farmer's Market"]
events = V.fromList ["start", "firstQuartile", "midpoint", "thirdQuartile", "complete"]
types = V.fromList ["video/mp4", "video/mp4", "video/webm", "image/jpeg"]

lengths :: Vector Int
lengths = V.fromList [10, 15, 20, 30]

sizes :: Vector (Int, Int)
sizes =
  V.fromList
    [(1080, 1920), (1920, 1080), (768, 1366), (1366, 768), (1280, 720), (540, 960), (2160, 3840), (3840, 2160)]

data Request = Request {screen :: Screen, maxBitrate :: Int, url :: Text}

data Play = Play {system :: Text, inline :: Inline, linear :: Linear, media :: Media}

data Ending = Ok Play | Missing | Malformed Fault | Empty | Refused | TooDeep | NoMedia

-- | The number of an ending and its error code, which is 0 if the chain ends well.
codesOf :: Ending -> (Int, Int)
codesOf = \case
  Ok _ -> (0, 0)
  Missing -> (1, 301)
  Malformed _ -> (2, 100)
  Empty -> (3, 303)
  Refused -> (4, 302)
  TooDeep -> (5, 302)
  NoMedia -> (6, 403)

-- | What the documents of a chain add up to.
data Collected = Collected {documents :: Int, impressions :: [Text], trackings :: [Tracking], errors :: [Text]}

-- The ad server

type Server = HashMap Text Text

pick :: Vector a -> State Rng a
pick from = (from !) <$> below (V.length from)

drawTrackUrl :: Text -> Text -> State Rng Text
drawTrackUrl ad kind =
  (\word -> T.concat ["https://track.example/", kind, "?ad=", ad, "&r=", T.pack (showHex word "")]) <$> nextWord

drawMedia :: Text -> State Rng Media
drawMedia path = do
  kind <- pick types
  streaming <- (== 0) <$> below 5
  (width, height) <- pick sizes
  bitrate <- (\n -> 500 + n * 100) <$> below 100
  pure Media {kind, streaming, width, height, bitrate, url = T.concat [path, "?w=", T.show width, "&h=", T.show height]}

-- | Takes the URL that a wrapper points to; an inline ad has none.
drawAd :: Int -> Int -> Maybe Text -> State Rng Ad
drawAd chain hop next = do
  system <- pick systems
  errorCount <- below 2
  errors <- replicateM errorCount ((<> "&code=[ERRORCODE]") <$> trackUrl "error")
  impressionCount <- (1 +) <$> below 3
  impressions <- replicateM impressionCount (trackUrl "impression")
  trackings <- mapM (\event -> Tracking event <$> trackUrl event) (V.toList events)
  case next of
    Just following -> do
      mayFollow <- (/= 0) <$> below 20
      let linear = Linear {seconds = 0, clickThrough = "", trackings, media = []}
      pure Ad {id = ad, system, errors, impressions, linear, body = Wrapper following mayFollow}
    Nothing -> do
      title <- pick titles
      advertiser <- pick advertisers
      priceCents <- (50 +) <$> below 5000
      seconds <- pick lengths
      clickThrough <- trackUrl "click"
      fileCount <- (6 +) <$> below 8
      media <- mapM (drawMedia . fileUrl) [0 .. fileCount - 1]
      let linear = Linear {seconds, clickThrough, trackings, media}
      pure Ad {id = ad, system, errors, impressions, linear, body = InLine Inline {title, advertiser, priceCents}}
  where
    ad = T.concat [T.show chain, "-", T.show hop]
    trackUrl = drawTrackUrl ad
    fileUrl :: Int -> Text
    fileUrl k = T.concat ["https://cdn.example/", T.show chain, "/", T.show k]

damage :: Int -> Text -> Text
damage flaw xml = case flaw of
  2 -> T.dropEnd (T.length "</Creative>") (fst (T.breakOnEnd "</Creative>" xml))
  3 -> replaceFirst "</AdSystem>" "</AdSytem>" xml
  4 -> replaceFirst "<AdSystem>" "<AdSystem>&nbsp;" xml
  5 -> replaceFirst "bitrate=\"" "bitrate=\"x" xml
  _ -> xml

replaceFirst :: Text -> Text -> Text -> Text
replaceFirst old new text
  | T.null found = text
  | otherwise = T.concat [before, new, T.drop (T.length old) found]
  where
    (before, found) = T.breakOn old text

-- | The documents of one chain by URL, and the request that starts it.
drawChain :: Vector Screen -> Int -> Int -> State Rng (Request, [(Text, Text)])
drawChain pool i chain = do
  screen <- pick pool
  maxBitrate <- (4000 +) <$> below 8000
  few <- below 4
  isLong <- (== 0) <$> below 50
  flaw <- below 40
  let wrappers = if isLong then 7 else few
      drawDocument hop = do
        let isLast = hop == wrappers
        ad <- drawAd chain hop (if isLast then Nothing else Just (urlOf (hop + 1)))
        cdata <- (== 0) <$> below 2
        references <- (== 0) <$> below 2
        let !xml = writeDocument Style {cdata, references} (if isLast && flaw == 1 then Nothing else Just ad)
        pure $
          if
            | not isLast -> [(urlOf hop, xml)]
            | flaw == 0 -> []
            | otherwise -> [(urlOf hop, damage flaw xml)]
  published <- mapM drawDocument [0 .. wrappers]
  pure (Request {screen, maxBitrate, url = urlOf 0}, concat published)
  where
    urlOf :: Int -> Text
    urlOf hop = T.concat ["https://ads.example/v?chain=", T.show chain, "&hop=", T.show hop, "&t=", T.show i]

-- Resolving

-- | The playable file nearest to the screen in size, then the one with the highest bit rate, then the first.
pickMedia :: Request -> [Media] -> Maybe Media
pickMedia Request {screen, maxBitrate} files = case filter isPlayable files of
  [] -> Nothing
  playable -> Just (minimumBy (comparing (\file -> (distance file, Down file.bitrate))) playable)
  where
    isPlayable file =
      file.kind == "video/mp4"
        && not file.streaming
        && file.bitrate <= maxBitrate
        && (file.height > file.width) == (screen.height > screen.width)
    distance file = abs (file.width - screen.width) + abs (file.height - screen.height)

resolve :: Server -> Request -> (Ending, Collected)
resolve server request = go request.url True Collected {documents = 0, impressions = [], trackings = [], errors = []}
  where
    go url mayFollow before
      | before.documents > maxWrappers = (TooDeep, before)
      | otherwise = case readDocument <$> HashMap.lookup url server of
          Nothing -> (Missing, before)
          Just (Left XmlError {fault}) -> (Malformed fault, counted)
          Just (Right Nothing) -> (Empty, counted)
          Just (Right (Just ad)) -> case ad.body of
            InLine inline -> case pickMedia request ad.linear.media of
              Nothing -> (NoMedia, collected)
              Just media -> (Ok Play {system = ad.system, inline, linear = ad.linear, media}, collected)
            Wrapper next more
              | mayFollow -> go next more collected
              | otherwise -> (Refused, collected)
            where
              collected =
                Collected
                  { documents = counted.documents,
                    impressions = before.impressions ++ ad.impressions,
                    trackings = before.trackings ++ ad.linear.trackings,
                    errors = before.errors ++ ad.errors
                  }
      where
        counted = before {documents = before.documents + 1}

hashResolution :: Hash -> (Ending, Collected) -> Hash
hashResolution hash (ending, Collected {documents, impressions, trackings, errors}) = case ending of
  Ok Play {system, inline, linear, media} ->
    shared
      `addString` system
      `addString` inline.title
      `addString` inline.advertiser
      `addInt` inline.priceCents
      `addInt` linear.seconds
      `addString` linear.clickThrough
      `addString` media.url
      `addInt` media.bitrate
  _ -> hashAll addString shared (map (replaceFirst "[ERRORCODE]" (T.show code)) errors)
  where
    (number, code) = codesOf ending
    faultNumber = case ending of
      Malformed fault -> fromEnum fault + 1
      _ -> 0
    shared = hashAll hashTracking (hashAll addString start impressions) trackings
    start = hash `addInt` number `addInt` documents `addInt` faultNumber
    hashTracking h Tracking {event, url} = h `addString` event `addString` url
    hashAll :: (Hash -> a -> Hash) -> Hash -> [a] -> Hash
    hashAll combine h items = foldl' combine (addInt h (length items)) items

iteration :: Vector Screen -> Int -> State Rng Word32
iteration pool i = do
  (requests, published) <- mapAndUnzipM (drawChain pool i) [0 .. chainCount - 1]
  let server = HashMap.fromList (concat published)
  pure (hashValue (foldl' hashResolution newHash (map (resolve server) requests)))

main :: IO ()
main = do
  screens <- prepared (makePool poolSize 5)
  run $ \i -> do
    pool <- opaque screens
    pure (evalState (iteration pool i) (newRng (fromIntegral i)))
