module Main (main) where

import Control.Monad (replicateM)
import Control.Monad.State.Strict (State, evalState)
import Data.Aeson (Value (..), encode, object, (.=))
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteString (ByteString)
import Data.ByteString qualified as B
import Data.ByteString.Lazy qualified as L
import Data.Text (Text)
import Data.Text qualified as T
import Data.Vector (Vector, (!))
import Data.Vector qualified as V
import Lib
import Lib.Pool (Screen, countries, makePool, venues)
import Lib.Pool qualified as Pool
import Translate

requestCount, requestsPerRound, nowMs :: Int
requestCount = 4096
requestsPerRound = 3000
nowMs = 1_798_000_000_000

-- | In the order of the pool's.
countryCodes, venueTypes :: Vector Text
countryCodes = V.fromList ["AUT", "BEL", "DNK", "EST", "ESP", "FIN", "FRA", "GBR", "IRL", "NLD", "NOR", "SWE"]
venueTypes =
  V.fromList
    [ "transit.airports", "transit.buses.shelter", "leisure.cafes", "leisure.cinemas",
      "health.gyms", "retail.malls", "transit.subway", "office.lobbies",
      "retail.gas_stations", "leisure.bars", "transit.train_stations", "retail.convenience",
      "leisure.stadiums", "outdoor.urban_panels", "retail.grocery", "education.colleges"
    ]

categoryCodes, currencies, publishers :: Vector Text
categoryCodes =
  V.fromList
    [ "IAB7-39", "IAB7-42", "IAB8-5", "IAB8-18", "IAB9-7", "IAB11-4",
      "IAB14-1", "IAB23", "IAB25-3", "IAB26", "IAB24"
    ]
currencies = V.fromList ["EUR", "GBP", "DKK", "NOK", "SEK"]
publishers = V.fromList ["Café Média", "Nordlicht \"Außen\"", "Señal & Co", "Big Screen 🎬"]

userAgent :: Text
userAgent =
  "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36 Player/8.2"

-- | The ten ways in which one request in ten is broken.
data Defect = Cut | Type | Id | Dooh | Tmax | At | Cur | Venue | Imp | Media
  deriving stock (Bounded, Enum, Eq)

defects :: Vector Defect
defects = V.fromList [minBound ..]

pick :: Vector a -> State Rng a
pick from = (from !) <$> below (V.length from)

only :: Bool -> State Rng a -> State Rng (Maybe a)
only wanted value = if wanted then Just <$> value else pure Nothing

-- | 'Nothing' every second time on average.
sometimes :: State Rng a -> State Rng (Maybe a)
sometimes value = below 2 >>= \n -> only (n == 0) value

-- | From the first number up, as many as are drawn below the second.
spread :: Int -> Int -> State Rng Int
spread least count = (least +) <$> below count

-- | An object without the members that are null.
compact :: [(KeyMap.Key, Value)] -> Value
compact = object . filter ((/= Null) . snd)

makeRequest :: Screen -> State Rng ByteString
makeRequest screen = do
  isBroken <- (== 0) <$> below 10
  defect <- only isBroken (pick defects)
  let has wanted = defect == Just wanted
  at <- if has At then pure (Just 7) else sometimes (spread 1 3)
  badv <- sometimes (makeTexts 6 ((\n -> T.concat ["brand", T.show n, ".example"]) <$> below 500))
  bcat <- sometimes (makeTexts 8 (pick categoryCodes))
  cur <- if has Cur then pure (Just ["XBT"]) else sometimes ((\currency -> [currency, "USD"]) <$> pick currencies)
  hasDevice <- (/= 0) <$> below 8
  device <- only hasDevice (makeDevice screen)
  dooh <- only (not (has Dooh)) (makeDooh screen (has Venue))
  requestId <- only (not (has Id)) makeId
  imps <- if has Imp then pure [] else makeImps screen (has Media)
  gdpr <- below 2
  source <- sometimes makeSource
  test <- sometimes (below 2)
  tmax <- case defect of
    Just Tmax -> pure (Number 40)
    Just Type -> pure (String "120")
    _ -> maybe Null (Number . fromIntegral) <$> sometimes (spread 100 400)
  let text =
        toText $
          compact
            [ "at" .= at,
              "badv" .= badv,
              "bcat" .= bcat,
              "cur" .= (cur :: Maybe [Text]),
              "device" .= device,
              "dooh" .= dooh,
              "id" .= requestId,
              "imp" .= imps,
              "regs" .= object ["coppa" .= zero, "ext" .= object ["gdpr" .= gdpr], "gpp_sid" .= [2 :: Int, 6]],
              "source" .= source,
              "test" .= test,
              "tmax" .= tmax
            ]
  pure (if has Cut then B.init text else text)
  where
    zero = 0 :: Int
    toText = L.toStrict . encode

-- | Fewer than the limit.
makeTexts :: Int -> State Rng Text -> State Rng [Text]
makeTexts limit text = below limit >>= \count -> replicateM count text

makeId :: State Rng Text
makeId = T.intercalate "-" <$> replicateM 4 (T.show <$> spread 10_000_000 90_000_000)

makeDevice :: Screen -> State Rng Value
makeDevice screen = do
  geo <- sometimes (pure position)
  ifa <- makeId
  ip <- replicateM 3 (T.show <$> below 256)
  pure $
    compact
      [ "devicetype" .= (8 :: Int),
        "geo" .= geo,
        "h" .= screen.height,
        "ifa" .= ifa,
        "ip" .= T.intercalate "." ("10" : ip),
        "os" .= String "Linux",
        "ua" .= userAgent,
        "w" .= screen.width
      ]
  where
    position =
      object
        [ "city" .= screen.city,
          "country" .= ((countryCodes !) <$> V.elemIndex screen.country countries),
          "lat" .= micros screen.lat,
          "lon" .= micros screen.lon,
          "type" .= (1 :: Int)
        ]
    micros degrees = floor (degrees * 1_000_000) :: Int

makeDooh :: Screen -> Bool -> State Rng Value
makeDooh screen isUnknownVenue = do
  publisherId <- ("pub-" <>) . T.show <$> below 200
  publisher <- pick publishers
  pure $
    object
      [ "domain" .= String "screens.example.com",
        "id" .= screen.code,
        "name" .= screen.name,
        "publisher" .= object ["id" .= publisherId, "name" .= publisher],
        "venuetype" .= if isUnknownVenue then [Just "space.station"] else [Just "partner.custom", venueType],
        "venuetypetax" .= (1 :: Int)
      ]
  where
    venueType = (venueTypes !) <$> V.elemIndex screen.venue venues

makeSource :: State Rng Value
makeSource = do
  count <- spread 1 3
  sellers <- replicateM count (T.show <$> below 100_000)
  tid <- makeId
  pure $
    object
      [ "fd" .= one,
        "schain" .= object ["complete" .= one, "nodes" .= zipWith node [0 ..] sellers, "ver" .= String "1.0"],
        "tid" .= tid
      ]
  where
    one = 1 :: Int
    node :: Int -> Text -> Value
    node n sid = object ["asi" .= T.concat ["ssp", T.show n, ".example"], "hp" .= one, "sid" .= sid]

makeImps :: Screen -> Bool -> State Rng [Value]
makeImps screen isWithoutMedia = do
  count <- spread 1 4
  mapM (makeImp screen isWithoutMedia) [1 .. count]

makeImp :: Screen -> Bool -> Int -> State Rng Value
makeImp screen isWithoutMedia number = do
  isBanner <- if isWithoutMedia then pure False else (== 0) <$> below 3
  bidfloor <- sometimes (spread (-500_000) 20_000_000)
  currency <- sometimes (pick currencies)
  dt <- sometimes (spread (nowMs `quot` 1000) 600)
  pmp <- sometimes makePmp
  multiplier <- sometimes (spread 100 20_000)
  video <- only (not isWithoutMedia && not isBanner) (makeVideo screen)
  pure $
    compact
      [ "banner" .= if isBanner then banner else Null,
        "bidfloor" .= bidfloor,
        "bidfloorcur" .= currency,
        "dt" .= dt,
        "id" .= T.show number,
        "instl" .= one,
        "pmp" .= pmp,
        "qty" .= ((\n -> object ["multiplier" .= n, "sourcetype" .= one]) <$> multiplier),
        "secure" .= one,
        "video" .= video
      ]
  where
    one = 1 :: Int
    banner = object ["h" .= screen.height, "mimes" .= [String "image/jpeg", "image/png"], "w" .= screen.width]

makePmp :: State Rng Value
makePmp = do
  count <- spread 1 3
  deals <- replicateM count makeDeal
  privateAuction <- below 2
  pure (object ["deals" .= deals, "private_auction" .= privateAuction])

makeVideo :: Screen -> State Rng Value
makeVideo screen = do
  maxduration <- sometimes (spread 10 20)
  minduration <- sometimes (spread 3 9)
  pure $
    compact
      [ "h" .= screen.height,
        "maxduration" .= maxduration,
        "mimes" .= [String "video/mp4", "video/webm"],
        "minduration" .= minduration,
        "protocols" .= [2 :: Int, 3, 5, 6],
        "w" .= screen.width
      ]

makeDeal :: State Rng Value
makeDeal = do
  at <- sometimes (spread 1 3)
  bidfloor <- sometimes (below 20_000_000)
  dealId <- ("deal-" <>) . T.show <$> below 5000
  wseat <- sometimes (spread 1 3 >>= \count -> replicateM count (("seat-" <>) . T.show <$> below 90))
  pure (compact ["at" .= at, "bidfloor" .= bidfloor, "id" .= dealId, "wseat" .= wseat])

hashReply :: Int -> Hash -> Either Rejection PartnerRequest -> Hash
hashReply i hash result
  | i `rem` 8 == 7 = addBytes hash reply
  | otherwise = addInt hash (B.length reply)
  where
    reply = L.toStrict (either encode encode result)

main :: IO ()
main = do
  requests <- prepared (evalState (V.mapM makeRequest (makePool requestCount 1)) (newRng 3))
  run $ \i -> do
    texts <- opaque requests
    let start = evalState (below requestCount) (newRng (fromIntegral i))
        answer hash k =
          hashReply i hash (translate (texts ! ((start + k) `rem` requestCount)) (nowMs + 60_000 * i + k))
    pure (hashValue (foldl' answer newHash [0 .. requestsPerRound - 1]))
