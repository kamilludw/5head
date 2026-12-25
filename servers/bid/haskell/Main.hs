{-# LANGUAGE DerivingVia #-}

module Main (main) where

import Control.Concurrent.Async (forConcurrently)
import Control.Exception (try)
import Control.Monad (filterM, zipWithM)
import Data.Aeson (FromJSON, ToJSON, decode, encode)
import Data.ByteString.Lazy (ByteString)
import Data.IORef (IORef, atomicModifyIORef', newIORef, readIORef)
import Data.Text (Text)
import Data.Text qualified as T
import GHC.Clock (getMonotonicTime)
import GHC.Generics (Generic, Generically (..))
import Network.HTTP.Client (HttpException, Manager, ManagerSettings (..))
import Network.HTTP.Client qualified as Http
import Network.HTTP.Types (hContentType, status200, statusCode)
import Network.Wai (Application, Request (..))
import Network.Wai.Handler.Warp (defaultSettings)
import System.Environment (lookupEnv)
import System.Timeout (timeout)
import Web

-- | A time on the monotonic clock, or how long something takes.
type Seconds = Double

failuresToOpen :: Int
failuresToOpen = 10

openFor :: Seconds
openFor = 1

data Breaker = Breaker {failures :: Int, openUntil :: Seconds}

allows :: Seconds -> Breaker -> Bool
allows now breaker = now >= breaker.openUntil

record :: Bool -> Seconds -> Breaker -> Breaker
record succeeded now breaker
  | succeeded = Breaker {failures = 0, openUntil = breaker.openUntil}
  | failures >= failuresToOpen = Breaker {failures, openUntil = now + openFor}
  | otherwise = Breaker {failures, openUntil = breaker.openUntil}
  where
    failures = breaker.failures + 1

data Dsp = Dsp {index :: Int, request :: Http.Request, breaker :: IORef Breaker}

data Exchange = Exchange {manager :: Manager, deadline :: Seconds, dsps :: [Dsp]}

data BidRequest = BidRequest {id :: Text, screenId :: Int, floorCents :: Int, category :: Int}
  deriving stock (Generic)
  deriving (FromJSON, ToJSON) via Generically BidRequest

data Answer = Answer {priceCents :: Int, adId :: Text}
  deriving stock (Generic)
  deriving (FromJSON) via Generically Answer

data Bid = Bid {dsp :: Int, adId :: Text, priceCents :: Int}
  deriving stock (Generic)
  deriving (ToJSON) via Generically Bid

data Outcome = Priced Bid | NoBid | Failure

data Settlement = Settlement {id :: Text, winner :: Maybe Bid, bids :: Int, noBids :: Int, failures :: Int, skipped :: Int}
  deriving stock (Generic)
  deriving (ToJSON) via Generically Settlement

handleBid :: Exchange -> BidRequest -> IO Settlement
handleBid exchange request = do
  now <- getMonotonicTime
  open <- filterM (fmap (allows now) . readIORef . (.breaker)) exchange.dsps
  let payload = encode request
  outcomes <- forConcurrently open (ask exchange.manager payload request.floorCents (now + exchange.deadline))
  pure (settle request (length exchange.dsps - length open) outcomes)

ask :: Manager -> ByteString -> Int -> Seconds -> Dsp -> IO Outcome
ask manager payload floorCents deadline dsp = do
  start <- getMonotonicTime
  answer <- timeout (max 0 (ceiling ((deadline - start) * 1_000_000))) (try @HttpException (Http.httpLbs request manager))
  let outcome = case answer of
        Just (Right response) -> judge dsp.index floorCents response
        _ -> Failure
      succeeded = case outcome of
        Failure -> False
        _ -> True
  end <- getMonotonicTime
  atomicModifyIORef' dsp.breaker (\breaker -> (record succeeded end breaker, outcome))
  where
    request = dsp.request {Http.requestBody = Http.RequestBodyLBS payload}

judge :: Int -> Int -> Http.Response ByteString -> Outcome
judge dsp floorCents response = case statusCode (Http.responseStatus response) of
  204 -> NoBid
  200 | Just Answer {priceCents, adId} <- decode (Http.responseBody response) ->
    if priceCents < floorCents then NoBid else Priced Bid {dsp, adId, priceCents}
  _ -> Failure

settle :: BidRequest -> Int -> [Outcome] -> Settlement
settle request skipped outcomes =
  Settlement
    { id = request.id,
      winner = (\bid -> Bid {dsp = bid.dsp, adId = bid.adId, priceCents = second}) <$> best,
      bids = length bids,
      noBids = length [() | NoBid <- outcomes],
      failures = length [() | Failure <- outcomes],
      skipped
    }
  where
    bids = [bid | Priced bid <- outcomes]
    (best, second) = foldl' rank (Nothing, request.floorCents) bids

-- | Takes the best bid and the second price so far one bid further.
rank :: (Maybe Bid, Int) -> Bid -> (Maybe Bid, Int)
rank (Just best, second) bid
  | bid.priceCents <= best.priceCents = (Just best, max second bid.priceCents)
rank (best, second) bid = (Just bid, maybe second (.priceCents) best)

app :: Exchange -> Application
app exchange request respond = case (request.requestMethod, request.pathInfo) of
  ("POST", ["bid"]) -> readJson request >>= maybe (pure badRequest) (fmap (json status200) . handleBid exchange) >>= respond
  _ -> fallback request respond

newDsp :: Int -> Text -> IO Dsp
newDsp index url = do
  base <- Http.parseRequest (T.unpack url)
  let request = base {Http.method = "POST", Http.requestHeaders = [(hContentType, "application/json")]}
  breaker <- newIORef Breaker {failures = 0, openUntil = 0}
  pure Dsp {index, request, breaker}

main :: IO ()
main = do
  deadlineMs <- maybe 50 read <$> lookupEnv "DEADLINE_MS"
  urls <- maybe [] (filter (not . T.null) . T.splitOn "," . T.pack) <$> lookupEnv "DSPS"
  dsps <- zipWithM newDsp [0 ..] urls
  manager <-
    Http.newManager
      Http.defaultManagerSettings
        { -- The default keeps 10 idle connections per host and 512 in all, which would reconnect on most requests.
          managerConnCount = 1000,
          managerIdleConnectionCount = maxBound,
          managerResponseTimeout = Http.responseTimeoutNone,
          -- By default a request whose connection breaks is sent again. Here that is a failure.
          managerRetryableException = const False
        }
  serve defaultSettings (app Exchange {manager, deadline = deadlineMs / 1000, dsps})
