module Main (main) where

import Control.DeepSeq (NFData)
import Control.Monad (foldM, forM_, replicateM, void, when, (>=>))
import Control.Monad.Except (throwError)
import Control.Monad.ST (ST)
import Control.Monad.State.Strict (State, StateT, evalState, evalStateT, get, lift, runStateT, state)
import Data.Bits (shiftL, shiftR, xor, (.&.), (.|.))
import Data.ByteString (ByteString)
import Data.ByteString qualified as B
import Data.Foldable (toList)
import Data.Sequence (Seq, (|>))
import Data.Sequence qualified as Seq
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding (decodeUtf8', encodeUtf8)
import Data.Vector (Vector, (!))
import Data.Vector qualified as V
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable (STVector)
import Data.Vector.Unboxed.Mutable qualified as M
import Data.Word (Word64, Word8)
import GHC.Float (castDoubleToWord64, castWord64ToDouble)
import GHC.Generics (Generic)
import Lib
import Lib.Pool qualified as Pool
import Numeric (showHex)

type Bytes = U.Vector Word8

requestCount, requestsPerRound, nowUs :: Int
requestCount = 2048
requestsPerRound = 16_000
nowUs = 1_798_000_000_000_000

places :: Vector Text
places = V.fromList ["", "Main hall", "Café am Bahnhof", "Østre gate", "駅前 2番", "Rooftop 🌇 west"]

data Request = Request
  { requestId :: Text,
    receivedUs :: Int,
    test :: Bool,
    screen :: Screen,
    spots :: Seq Spot,
    blockedCategories :: U.Vector Int,
    blockedDomains :: Seq Text
  }
  deriving stock (Generic)

data Screen = Screen
  { code :: Text,
    place :: Text,
    latMicro :: Int,
    lonMicro :: Int,
    width :: Int,
    height :: Int,
    token :: ByteString
  }
  deriving stock (Generic)

data Spot = Spot
  { spotId :: Int,
    floorPrice :: Double,
    impressions :: Double,
    durationsMs :: U.Vector Int,
    deals :: Seq Deal
  }
  deriving stock (Generic)

data Deal = Deal {dealId :: Text, price :: Double, balanceMicros :: Int}
  deriving stock (Generic)

-- | What the reader does not know yet.
data Trace = Trace {session :: Int, shard :: Int, origin :: Text}
  deriving stock (Generic)

instance NFData Request

instance NFData Screen

instance NFData Spot

instance NFData Deal

instance NFData Trace

-- | How a value is written. The reader can't skip any other wire type.
data Wire = Varint | Fixed64 | Delimited | Fixed32

wireNumber :: Wire -> Int
wireNumber Varint = 0
wireNumber Fixed64 = 1
wireNumber Delimited = 2
wireNumber Fixed32 = 5

maxVarintSize, maxInt :: Int
maxVarintSize = 8
maxInt = 1 `shiftL` 53 - 1

-- Writing

-- | The rest of the vector is free.
data Buffer s = Buffer {bytes :: STVector s Word8, used :: Int}

-- | Writes something behind what is there.
type Put s = Buffer s -> ST s (Buffer s)

-- | Makes room for some more bytes.
reserve :: Int -> Put s
reserve count buffer
  | needed <= M.length buffer.bytes = pure buffer
  | otherwise = do
      bytes <- M.grow buffer.bytes (max needed (2 * M.length buffer.bytes) - M.length buffer.bytes)
      pure Buffer {bytes, used = buffer.used}
  where
    needed = buffer.used + count

putByte :: Word8 -> Put s
putByte byte = reserve 1 >=> \buffer -> do
  M.write buffer.bytes buffer.used byte
  pure Buffer {bytes = buffer.bytes, used = buffer.used + 1}

putBytes :: ByteString -> Put s
putBytes content = reserve (B.length content) >=> \buffer -> do
  forM_ [0 .. B.length content - 1] $ \n -> M.write buffer.bytes (buffer.used + n) (B.index content n)
  pure Buffer {bytes = buffer.bytes, used = buffer.used + B.length content}

putVarint :: Int -> Put s
putVarint n
  | n > 127 = putByte (fromIntegral n .|. 128) >=> putVarint (n `shiftR` 7)
  | otherwise = putByte (fromIntegral n)

-- | The low one first.
putFixed :: Int -> Word64 -> Put s
putFixed size bits = putEach (\n -> putByte (fromIntegral (bits `shiftR` (8 * n)))) [0 .. size - 1]

putTag :: Int -> Wire -> Put s
putTag field wire = putVarint (field `shiftL` 3 .|. wireNumber wire)

putInt :: Int -> Int -> Put s
putInt field n
  | n == 0 = pure
  | otherwise = putTag field Varint >=> putVarint n

putSigned :: Int -> Int -> Put s
putSigned field n = putInt field (if n < 0 then -2 * n - 1 else 2 * n)

putDouble :: Int -> Double -> Put s
putDouble field x
  | x == 0 = pure
  | otherwise = putTag field Fixed64 >=> putFixed 8 (castDoubleToWord64 x)

putFixed32 :: Int -> Int -> Put s
putFixed32 field n
  | n == 0 = pure
  | otherwise = putTag field Fixed32 >=> putFixed 4 (fromIntegral n)

-- | One byte is kept free for the length. If that needs more, the content moves up.
putNested :: Int -> Put s -> Put s
putNested field content before = do
  opened <- (putTag field Delimited >=> putByte 0) before
  written <- content opened
  let start = opened.used
      size = written.used - start
      extra = varintSize size - 1
  roomy <- reserve extra written
  when (extra > 0) $ M.move (M.slice (start + extra) size roomy.bytes) (M.slice start size roomy.bytes)
  _ <- putVarint size Buffer {bytes = roomy.bytes, used = start - 1}
  pure Buffer {bytes = roomy.bytes, used = written.used + extra}

varintSize :: Int -> Int
varintSize n
  | n > 127 = 1 + varintSize (n `shiftR` 7)
  | otherwise = 1

putBlob :: Int -> ByteString -> Put s
putBlob field content
  | B.null content = pure
  | otherwise = putNested field (putBytes content)

putText :: Int -> Text -> Put s
putText field = putBlob field . encodeUtf8

putPacked :: Int -> U.Vector Int -> Put s
putPacked field numbers
  | U.null numbers = pure
  | otherwise = putNested field (\buffer -> U.foldM' (flip putVarint) buffer numbers)

putEach :: (Foldable list) => (a -> Put s) -> list a -> Put s
putEach put items buffer = foldM (flip put) buffer items

putScreen :: Screen -> Put s
putScreen screen =
  putText 1 screen.code
    >=> putText 2 screen.place
    >=> putSigned 3 screen.latMicro
    >=> putSigned 4 screen.lonMicro
    >=> putInt 5 screen.width
    >=> putInt 6 screen.height
    >=> putBlob 7 screen.token

putDeal :: Deal -> Put s
putDeal deal = putText 1 deal.dealId >=> putDouble 2 deal.price >=> putSigned 3 deal.balanceMicros

putSpot :: Spot -> Put s
putSpot spot =
  putInt 1 spot.spotId
    >=> putDouble 2 spot.floorPrice
    >=> putDouble 3 spot.impressions
    >=> putPacked 4 spot.durationsMs
    >=> putEach (putNested 5 . putDeal) spot.deals

putRequest :: Request -> Trace -> Put s
putRequest request trace =
  putText 1 request.requestId
    >=> putInt 2 request.receivedUs
    >=> putInt 3 (fromEnum request.test)
    >=> putNested 4 (putScreen request.screen)
    >=> putEach (putNested 5 . putSpot) request.spots
    >=> putPacked 6 request.blockedCategories
    -- An element is written even if it is empty.
    >=> putEach (putNested 7 . putBytes . encodeUtf8) request.blockedDomains
    >=> putInt 16 trace.session
    >=> putFixed32 17 trace.shard
    >=> putText 18 trace.origin

encode :: Request -> Trace -> Bytes
encode request trace = U.create $ do
  empty <- M.new 512
  written <- putRequest request trace Buffer {bytes = empty, used = 0}
  pure (M.take written.used written.bytes)

-- Reading

data Fault = Truncated | BadVarint | BadTag | BadText | BadDouble
  deriving stock (Enum)

-- | Reads from the front of the bytes that are left.
type Get = StateT Bytes (Either Fault)

getBytes :: Int -> Get Bytes
getBytes size = do
  left <- get
  when (U.length left < size) $ throwError Truncated
  state (U.splitAt size)

getVarint :: Get Int
getVarint = go 0 0
  where
    go n before = do
      when (n == maxVarintSize) $ throwError BadVarint
      byte <- U.head <$> getBytes 1
      let value = before .|. fromIntegral (byte .&. 127) `shiftL` (7 * n)
      if byte > 127
        then go (n + 1) value
        else value <$ when (value > maxInt) (throwError BadVarint)

getSigned :: Get Int
getSigned = (\n -> (n `shiftR` 1) `xor` negate (n .&. 1)) <$> getVarint

getDouble :: Get Double
getDouble = do
  bits <- U.foldr (\byte bits -> bits `shiftL` 8 .|. fromIntegral byte) 0 <$> getBytes 8
  let x = castWord64ToDouble bits
  x <$ when (isNaN x || isInfinite x) (throwError BadDouble)

getNested :: Get Bytes
getNested = getVarint >>= getBytes

getBlob :: Get ByteString
getBlob = toByteString <$> getNested
  where
    toByteString content = fst (B.unfoldrN (U.length content) (\n -> Just (content U.! n, n + 1)) 0)

getText :: Get Text
getText = getBlob >>= either (const (throwError BadText)) pure . decodeUtf8'

-- | Appends a packed list.
getPacked :: U.Vector Int -> Get (U.Vector Int)
getPacked before = do
  content <- getNested
  numbers <- lift (U.unfoldrM next content)
  pure (before <> numbers)
  where
    next left
      | U.null left = pure Nothing
      | otherwise = Just <$> runStateT getVarint left

skip :: Wire -> Get ()
skip Varint = void getVarint
skip Fixed64 = void (getBytes 8)
skip Delimited = void getNested
skip Fixed32 = void (getBytes 4)

getWire :: Int -> Get Wire
getWire = \case
  0 -> pure Varint
  1 -> pure Fixed64
  2 -> pure Delimited
  5 -> pure Fixed32
  _ -> throwError BadTag

-- | Reads fields until the end of the message, each with its number and wire type.
getFields :: a -> (a -> (Int, Wire) -> Get a) -> Get a
getFields initial getField = go initial
  where
    go message = do
      left <- get
      if U.null left
        then pure message
        else do
          tag <- getVarint
          when (tag < 8) $ throwError BadTag
          wire <- getWire (tag .&. 7)
          !next <- getField message (tag `shiftR` 3, wire)
          go next

getMessage :: Get a -> Get a
getMessage message = getNested >>= lift . evalStateT message

getScreen :: Get Screen
getScreen = getFields emptyScreen $ \screen -> \case
  (1, Delimited) -> (\code -> screen {code}) <$> getText
  (2, Delimited) -> (\place -> screen {place}) <$> getText
  (3, Varint) -> (\latMicro -> screen {latMicro}) <$> getSigned
  (4, Varint) -> (\lonMicro -> screen {lonMicro}) <$> getSigned
  (5, Varint) -> (\width -> screen {width}) <$> getVarint
  (6, Varint) -> (\height -> screen {height}) <$> getVarint
  (7, Delimited) -> (\token -> screen {token}) <$> getBlob
  (_, wire) -> screen <$ skip wire

emptyScreen :: Screen
emptyScreen = Screen {code = "", place = "", latMicro = 0, lonMicro = 0, width = 0, height = 0, token = ""}

getDeal :: Get Deal
getDeal = getFields Deal {dealId = "", price = 0, balanceMicros = 0} $ \deal -> \case
  (1, Delimited) -> (\dealId -> deal {dealId}) <$> getText
  (2, Fixed64) -> (\price -> deal {price}) <$> getDouble
  (3, Varint) -> (\balanceMicros -> deal {balanceMicros}) <$> getSigned
  (_, wire) -> deal <$ skip wire

getSpot :: Get Spot
getSpot = getFields empty $ \spot -> \case
  (1, Varint) -> (\spotId -> spot {spotId}) <$> getVarint
  (2, Fixed64) -> (\floorPrice -> spot {floorPrice}) <$> getDouble
  (3, Fixed64) -> (\impressions -> spot {impressions}) <$> getDouble
  (4, Delimited) -> (\durationsMs -> spot {durationsMs}) <$> getPacked spot.durationsMs
  (5, Delimited) -> (\deal -> spot {deals = spot.deals |> deal}) <$> getMessage getDeal
  (_, wire) -> spot <$ skip wire
  where
    empty = Spot {spotId = 0, floorPrice = 0, impressions = 0, durationsMs = U.empty, deals = Seq.empty}

getRequest :: Get Request
getRequest = getFields empty $ \request -> \case
  (1, Delimited) -> (\requestId -> request {requestId}) <$> getText
  (2, Varint) -> (\receivedUs -> request {receivedUs}) <$> getVarint
  (3, Varint) -> (\n -> request {test = n /= 0}) <$> getVarint
  (4, Delimited) -> (\screen -> request {screen}) <$> getMessage getScreen
  (5, Delimited) -> (\spot -> request {spots = request.spots |> spot}) <$> getMessage getSpot
  (6, Delimited) -> (\blockedCategories -> request {blockedCategories}) <$> getPacked request.blockedCategories
  (7, Delimited) -> (\domain -> request {blockedDomains = request.blockedDomains |> domain}) <$> getText
  (_, wire) -> request <$ skip wire
  where
    empty =
      Request
        { requestId = "",
          receivedUs = 0,
          test = False,
          screen = emptyScreen,
          spots = Seq.empty,
          blockedCategories = U.empty,
          blockedDomains = Seq.empty
        }

decode :: Bytes -> Either Fault Request
decode = evalStateT getRequest

-- The requests

makeDeal :: State Rng Deal
makeDeal = do
  dealId <- ("deal-" <>) . T.show <$> below 100_000
  price <- hundredths <$> below 5000
  balanceMicros <- (\u -> floor ((u - 0.5) * 2 ^ (50 :: Int))) <$> float
  pure Deal {dealId, price, balanceMicros}

makeSpot :: Int -> State Rng Spot
makeSpot spotId = do
  floorPrice <- hundredths <$> below 2000
  impressions <- (\u -> 1 + u * 40) <$> float
  durationCount <- (1 +) <$> below 4
  durationsMs <- U.replicateM durationCount ((\n -> 1000 * (5 + n)) <$> below 26)
  dealCount <- below 4
  deals <- Seq.replicateA dealCount makeDeal
  pure Spot {spotId, floorPrice, impressions, durationsMs, deals}

hundredths :: Int -> Double
hundredths n = fromIntegral n / 100

makeRequest :: Pool.Screen -> State Rng Request
makeRequest screen = do
  requestId <- T.intercalate "-" <$> replicateM 2 (hex <$> nextWord)
  test <- (== 0) <$> below 10
  place <- (places !) <$> below (V.length places)
  token <- B.pack <$> replicateM 16 (fromIntegral <$> below 256)
  spotCount <- (1 +) <$> below 3
  spots <- Seq.fromList <$> mapM makeSpot [1 .. spotCount]
  categoryCount <- below 20
  blockedCategories <- U.replicateM categoryCount (below 1000)
  domainCount <- below 6
  blockedDomains <- Seq.replicateA domainCount ((\n -> T.concat ["brand", T.show n, ".example"]) <$> below 500)
  pure
    Request
      { requestId,
        receivedUs = 0,
        test,
        screen =
          Screen
            { code = screen.code,
              place,
              latMicro = floor (screen.lat * 1_000_000),
              lonMicro = floor (screen.lon * 1_000_000),
              width = screen.width,
              height = screen.height,
              token
            },
        spots,
        blockedCategories,
        blockedDomains
      }
  where
    hex word = T.justifyRight 8 '0' (T.pack (showHex word ""))

makeTrace :: State Rng Trace
makeTrace = do
  session <- (\u -> floor (u * 2 ^ (52 :: Int))) <$> float
  shard <- below 64
  origin <- ("edge-" <>) . T.show <$> below 40
  pure Trace {session, shard, origin}

hashRequest :: Bool -> Hash -> Request -> Hash
hashRequest withText hash request
  | withText = foldl' addString numbers texts `addBytes` screen.token
  | otherwise = numbers
  where
    screen = request.screen
    header =
      foldl'
        addInt
        (addFloat hash (fromIntegral request.receivedUs))
        [fromEnum request.test, screen.latMicro, screen.lonMicro, screen.width, screen.height, length request.spots]
    withSpots = foldl' (hashSpot withText) header request.spots
    numbers = hashNumbers withSpots request.blockedCategories `addInt` length request.blockedDomains
    texts = [request.requestId, screen.code, screen.place] ++ toList request.blockedDomains

hashSpot :: Bool -> Hash -> Spot -> Hash
hashSpot withText hash spot = foldl' hashDeal (addInt numbers (length spot.deals)) spot.deals
  where
    prices = hash `addInt` spot.spotId `addFloat` spot.floorPrice `addFloat` spot.impressions
    numbers = hashNumbers prices spot.durationsMs
    hashDeal before deal
      | withText = addString withPrice deal.dealId
      | otherwise = withPrice
      where
        withPrice = before `addFloat` deal.price `addFloat` fromIntegral deal.balanceMicros

-- | Their number, then each.
hashNumbers :: Hash -> U.Vector Int -> Hash
hashNumbers hash numbers = U.foldl' addInt (addInt hash (U.length numbers)) numbers

roundTrip :: Vector (Request, Trace) -> Int -> Int -> Hash -> Int -> State Rng Hash
roundTrip inputs i start hash k = do
  received <- if k `rem` 32 == 31 then damage encoded else pure encoded
  pure $! case decode received of
    Left fault -> withSize `addInt` (1 + fromEnum fault)
    Right decoded -> hashRequest (i `rem` 8 == 7) (withSize `addInt` 0) decoded
  where
    (request, trace) = inputs ! ((start + k) `rem` requestCount)
    encoded = encode request {receivedUs = nowUs + 60_000_000 * i + 1000 * k} trace
    withSize = addInt hash (U.length encoded)

damage :: Bytes -> State Rng Bytes
damage encoded = do
  at <- below (U.length encoded)
  byte <- fromIntegral <$> below 256
  pure (encoded U.// [(at, byte)])

main :: IO ()
main = do
  requests <- prepared (evalState (V.mapM makeInput (Pool.makePool requestCount 1)) (newRng 1))
  run $ \i -> do
    inputs <- opaque requests
    let roundTrips = do
          start <- below requestCount
          foldM (roundTrip inputs i start) newHash [0 .. requestsPerRound - 1]
    pure (hashValue (evalState roundTrips (newRng (fromIntegral i))))
  where
    makeInput screen = (,) <$> makeRequest screen <*> makeTrace
