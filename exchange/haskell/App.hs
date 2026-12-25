{-# LANGUAGE DerivingVia #-}

module App (App (..), app) where

import Auth (parseDigits, parseId, signToken, verifyToken)
import Control.Exception (throwIO)
import Control.Monad (unless, void, when)
import Control.Monad.Except (ExceptT (..), catchError, liftEither, runExceptT, throwError)
import Control.Monad.IO.Class (liftIO)
import Control.Monad.Trans (lift)
import Data.Aeson (FromJSON, ToJSON, decode, pairs, toEncoding, (.=))
import Data.Aeson.Encoding (Encoding, encodingToLazyByteString)
import Data.ByteString (ByteString)
import Data.ByteString.Builder (Builder, intDec)
import Data.ByteString.Char8 qualified as BC
import Data.ByteString.Lazy qualified as L
import Data.Char (isAsciiLower, isDigit)
import Data.Either (isRight)
import Data.Maybe (fromMaybe)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding (decodeUtf8Lenient, encodeUtf8)
import Data.Word (Word32)
import Database (Market (..), NewOrder (..), Order (..))
import Database qualified as Db
import Domain
import GHC.Generics (Generic, Generically (..))
import Hasql.Pool (Pool, UsageError)
import Hasql.Pool qualified as Pool
import Hasql.Session (Session)
import Hasql.Session qualified as Session
import Hasql.Statement (Statement)
import Network.HTTP.Types
import Network.Wai (Application, Request (..), Response, responseLBS, responseStream, strictRequestBody)
import System.IO (hPrint, stderr)

data ApiError
  = BadRequest
  | Unauthorized
  | Forbidden
  | NotFound
  | NameTaken
  | MarketClosed
  | OrderNotOpen
  | InsufficientFunds
  | Internal UsageError

data App = App {pool :: Pool, secret :: ByteString}

type Handler = ExceptT ApiError IO

type Database = ExceptT ApiError Session

app :: App -> Application
app env request respond = runExceptT (route env request) >>= either failure pure >>= respond

route :: App -> Request -> Handler Response
route env request = case (request.requestMethod, request.pathInfo) of
  ("GET", ["healthz"]) -> pure (json status200 (toEncoding Health {ok = True}))
  ("POST", ["users"]) -> createUser env request
  ("GET", ["markets"]) -> listMarkets env request
  ("GET", ["markets", market]) -> getMarket env market
  ("POST", ["markets", market, "orders"]) -> placeOrder env request market
  ("DELETE", ["orders", order]) -> cancelOrder env request order
  ("GET", ["me", "portfolio"]) -> portfolio env request
  ("GET", ["markets", market, "analytics"]) -> analytics env request market
  ("POST", ["markets", market, "simulate"]) -> runSimulation env request market
  ("POST", ["markets", market, "resolve"]) -> resolveMarket env request market
  ("GET", ["markets", market, "trades.csv"]) -> exportTrades env market
  _ -> throwError NotFound

failure :: ApiError -> IO Response
failure = \case
  BadRequest -> answer status400 "bad_request"
  Unauthorized -> answer status401 "unauthorized"
  Forbidden -> answer status403 "forbidden"
  NotFound -> answer status404 "not_found"
  NameTaken -> answer status409 "name_taken"
  MarketClosed -> answer status409 "market_closed"
  OrderNotOpen -> answer status409 "order_not_open"
  InsufficientFunds -> answer status422 "insufficient_funds"
  Internal cause -> hPrint stderr cause >> answer status500 "internal"
  where
    answer status code = pure (json status (toEncoding Failure {error = code}))

-- | With its length, as the other runtimes send it. Warp would send it in chunks.
json :: Status -> Encoding -> Response
json status value = responseLBS status headers body
  where
    body = encodingToLazyByteString value
    headers = [(hContentType, "application/json"), (hContentLength, BC.pack (show (L.length body)))]

-- What goes over the wire, beside the rows in Database.

newtype Health = Health {ok :: Bool}
  deriving stock (Generic)
  deriving (ToJSON) via Generically Health

newtype Failure = Failure {error :: Text}
  deriving stock (Generic)
  deriving (ToJSON) via Generically Failure

newtype UserRequest = UserRequest {name :: Text}
  deriving stock (Generic)
  deriving (FromJSON) via Generically UserRequest

data CreatedUser = CreatedUser {id :: Int, name :: Text, balance :: Int, token :: Text}
  deriving stock (Generic)
  deriving (ToJSON) via Generically CreatedUser

data MarketPage = MarketPage {markets :: [Market], next :: Maybe Int}
  deriving stock (Generic)
  deriving (ToJSON) via Generically MarketPage

data Book = Book {yes :: [Db.Level], no :: [Db.Level]}
  deriving stock (Generic)
  deriving (ToJSON) via Generically Book

data OrderRequest = OrderRequest {outcome :: Outcome, price :: Int, qty :: Int}
  deriving stock (Generic)
  deriving (FromJSON) via Generically OrderRequest

data FillView = FillView {tradeId :: Int, price :: Int, qty :: Int}
  deriving stock (Generic)
  deriving (ToJSON) via Generically FillView

data PlacedOrder = PlacedOrder {order :: Order, fills :: [FillView], balance :: Int}
  deriving stock (Generic)
  deriving (ToJSON) via Generically PlacedOrder

data CancelledOrder = CancelledOrder {order :: Order, balance :: Int}
  deriving stock (Generic)
  deriving (ToJSON) via Generically CancelledOrder

data Portfolio = Portfolio {balance :: Int, equity :: Int, positions :: [Db.Position], openOrders :: [Db.OpenOrder]}
  deriving stock (Generic)
  deriving (ToJSON) via Generically Portfolio

data SimulationRequest = SimulationRequest {paths :: Int, steps :: Int, seed :: Word32}
  deriving stock (Generic)
  deriving (FromJSON) via Generically SimulationRequest

newtype Resolution = Resolution {outcome :: Outcome}
  deriving stock (Generic)
  deriving (FromJSON) via Generically Resolution

data ResolvedMarket = ResolvedMarket {market :: Market, paidUsers :: Int, paidTotal :: Int}
  deriving stock (Generic)
  deriving (ToJSON) via Generically ResolvedMarket

newUserBalance :: Int
newUserBalance = 1_000_000

createUser :: App -> Request -> Handler Response
createUser env request = do
  UserRequest {name} <- readBody request
  let allowed c = isAsciiLower c || isDigit c || c == '_' || c == '-'
  unless (inRange 1 40 (T.length name) && T.all allowed name) (throwError BadRequest)
  userId <- runDatabase env (find NameTaken (name, newUserBalance) Db.insertUser)
  let token = decodeUtf8Lenient (signToken env.secret userId)
  pure (json status201 (toEncoding CreatedUser {id = userId, name, balance = newUserBalance, token}))

listMarkets :: App -> Request -> Handler Response
listMarkets env request = do
  let status = queryText request "status"
  unless (maybe True (`elem` ["open", "resolved"]) status) (throwError BadRequest)
  after <- queryInt request "after" 0 0 999_999_999
  limit <- queryInt request "limit" 20 1 100
  markets <- runDatabase env $
    query Db.MarketFilter {after, status, category = queryText request "category", limit} Db.selectMarkets
  let next = if length markets == limit then Just (last markets).id else Nothing
  pure (json status200 (toEncoding MarketPage {markets, next}))

getMarket :: App -> Text -> Handler Response
getMarket env rawId = do
  marketId <- pathId rawId
  (market, levels) <- runDatabase env ((,) <$> findMarket marketId <*> query marketId Db.selectLevels)
  let side outcome = take 10 [level | (name, level) <- levels, name == outcomeName outcome]
  pure (json status200 (pairs (Db.marketFields market <> "book" .= Book {yes = side Yes, no = side No})))

placeOrder :: App -> Request -> Text -> Handler Response
placeOrder env request rawId = do
  userId <- requireUser env request
  marketId <- pathId rawId
  OrderRequest {outcome, price, qty} <- readBody request
  unless (inRange 1 99 price && inRange 1 10_000 qty) (throwError BadRequest)
  placed <- runDatabase env $ transaction $ do
    lockOpenMarket marketId
    balance <- find Unauthorized userId Db.lockBalance
    when (price * qty > balance) (throwError InsufficientFunds)
    -- Every maker has at least 1 remaining, so `qty` makers always suffice.
    makers <-
      query
        Db.Crossing {marketId, outcome = outcomeName (opposite outcome), minPrice = 100 - price, takerId = userId, limit = qty}
        Db.selectMakers
    let Match {fills, remaining, spent} = matchOrder price qty makers
        status = if remaining == 0 then "filled" else "open"
        new = NewOrder {marketId, userId, outcome = outcomeName outcome, price, qty, remaining, status}
    orderId <- query new Db.insertOrder
    tradeIds <- if null fills then pure [] else recordFills new orderId outcome fills
    left <- query (userId, -spent) Db.credit
    pure
      PlacedOrder
        { order = Order {id = orderId, marketId, outcome = new.outcome, price, qty, remaining, status},
          fills = zipWith (\tradeId fill -> FillView {tradeId, price = fill.takerPrice, qty = fill.qty}) tradeIds fills,
          balance = left
        }
  pure (json status201 (toEncoding placed))

-- | Returns the ids of the new trades.
recordFills :: NewOrder -> Int -> Outcome -> [Fill] -> Database [Int]
recordFills new orderId outcome fills = do
  query (makerOrderIds, quantities) Db.fillMakers
  tradeIds <-
    query
      Db.NewTrades
        { marketId = new.marketId,
          takerOrderId = orderId,
          takerId = new.userId,
          takerOutcome = new.outcome,
          makerOrderIds,
          makerIds,
          yesPrices,
          quantities
        }
      Db.insertTrades
  query
    Db.NewPositions
      { marketId = new.marketId,
        userIds = makerIds ++ [new.userId],
        outcomes = map (const (outcomeName (opposite outcome))) fills ++ [new.outcome],
        quantities = quantities ++ [filled]
      }
    Db.addPositions
  query Db.MarketTrades {marketId = new.marketId, lastPrice = last yesPrices, filled} Db.updateLastPrice
  pure tradeIds
  where
    makerOrderIds = [fill.maker.orderId | fill <- fills]
    makerIds = [fill.maker.userId | fill <- fills]
    quantities = [fill.qty | fill <- fills]
    yesPrices = [if outcome == Yes then fill.takerPrice else fill.maker.price | fill <- fills]
    filled = new.qty - new.remaining

cancelOrder :: App -> Request -> Text -> Handler Response
cancelOrder env request rawId = do
  userId <- requireUser env request
  orderId <- pathId rawId
  cancelled <- runDatabase env $ transaction $ do
    (marketId, ownerId) <- find NotFound orderId Db.selectOrderOwner
    when (ownerId /= userId) (throwError Forbidden)
    void (query marketId Db.lockMarket)
    order <- find OrderNotOpen orderId Db.cancelOrder
    balance <- query (userId, order.price * order.remaining) Db.credit
    pure CancelledOrder {order, balance}
  pure (json status200 (toEncoding cancelled))

portfolio :: App -> Request -> Handler Response
portfolio env request = do
  userId <- requireUser env request
  (balance, positions, openOrders) <- runDatabase env $ do
    balance <- find Unauthorized userId Db.selectBalance
    positions <- query userId Db.selectPositions
    openOrders <- query userId Db.selectOpenOrders
    pure (balance, positions, openOrders)
  let equity = balance + sum [p.value | p <- positions] + sum [o.price * o.remaining | o <- openOrders]
  pure (json status200 (toEncoding Portfolio {balance, equity, positions, openOrders}))

analytics :: App -> Request -> Text -> Handler Response
analytics env request rawId = do
  marketId <- pathId rawId
  bucket <- queryInt request "bucket" 3600 1 86_400
  newestFirst <- runDatabase env (findMarket marketId >> query marketId Db.selectLatestTrades)
  pure (json status200 (toEncoding (analyse bucket (reverse newestFirst))))

runSimulation :: App -> Request -> Text -> Handler Response
runSimulation env request rawId = do
  marketId <- pathId rawId
  SimulationRequest {paths, steps, seed} <- readBody request
  unless (inRange 1 100_000 paths && inRange 1 1000 steps) (throwError BadRequest)
  market <- runDatabase env (findMarket marketId)
  pure (json status200 (toEncoding (simulate (fromMaybe 50 market.lastPrice) paths steps seed)))

resolveMarket :: App -> Request -> Text -> Handler Response
resolveMarket env request rawId = do
  userId <- requireUser env request
  when (userId /= 0) (throwError Forbidden)
  marketId <- pathId rawId
  Resolution {outcome} <- readBody request
  resolved <- runDatabase env $ transaction $ do
    lockOpenMarket marketId
    refunds <- query marketId Db.cancelOrders
    positions <- query marketId Db.deletePositions
    let owed = payouts (refunds ++ [(holder, 100 * if outcome == Yes then yes else no) | (holder, yes, no) <- positions])
        (userIds, amounts) = unzip owed
    void (query userIds Db.lockUsers)
    query (userIds, amounts) Db.creditAll
    market <- query (marketId, outcomeName outcome) Db.resolveMarket
    pure ResolvedMarket {market, paidUsers = length owed, paidTotal = sum amounts}
  pure (json status200 (toEncoding resolved))

exportTrades :: App -> Text -> Handler Response
exportTrades env rawId = do
  marketId <- pathId rawId
  void (runDatabase env (findMarket marketId))
  pure $ responseStream status200 [(hContentType, "text/csv")] $ \write flush -> do
    let batches after = do
          -- The 200 has gone out, so cutting the connection is the only way left to report an error.
          rows <- Pool.use env.pool (Session.statement (marketId, after) Db.selectTradesAfter) >>= either (throwIO . userError . show) pure
          write (foldMap csvLine rows)
          flush
          unless (length rows < 1000) (batches (last rows).id)
    write "id,yes_price,qty,maker_id,taker_id,ts\n"
    batches 0

csvLine :: Db.CsvRow -> Builder
csvLine row =
  intDec row.id <> column row.yesPrice <> column row.qty <> column row.makerId <> column row.takerId <> column row.time <> "\n"
  where
    column n = "," <> intDec n

requireUser :: App -> Request -> Handler Int
requireUser env request =
  maybe (throwError Unauthorized) pure (lookup hAuthorization request.requestHeaders >>= verifyToken env.secret)

pathId :: Text -> Handler Int
pathId raw = maybe (throwError NotFound) pure (parseId (encodeUtf8 raw))

queryText :: Request -> ByteString -> Maybe Text
queryText request name = maybe "" decodeUtf8Lenient <$> lookup name request.queryString

queryInt :: Request -> ByteString -> Int -> Int -> Int -> Handler Int
queryInt request name fallback low high = case lookup name request.queryString of
  Nothing -> pure fallback
  Just raw | Just n <- raw >>= parseDigits, inRange low high n -> pure n
  _ -> throwError BadRequest

inRange :: Int -> Int -> Int -> Bool
inRange low high n = low <= n && n <= high

readBody :: (FromJSON a) => Request -> Handler a
readBody request = liftIO (strictRequestBody request) >>= maybe (throwError BadRequest) pure . decode

-- | Runs it on one connection of the pool.
runDatabase :: App -> Database a -> Handler a
runDatabase env action = liftIO (Pool.use env.pool (runExceptT action)) >>= either (throwError . Internal) liftEither

-- | Commits if the action succeeds, and rolls back if it ends in an error.
transaction :: Database a -> Database a
transaction action = ExceptT $ do
  Session.script "BEGIN"
  -- A failed statement ends the session, and the pool would hand on the connection with the transaction still open.
  result <- runExceptT action `catchError` \cause -> Session.script "ROLLBACK" >> throwError cause
  Session.script (if isRight result then "COMMIT" else "ROLLBACK")
  pure result

query :: params -> Statement params a -> Database a
query params = lift . Session.statement params

-- | For a statement that may return no row, which is that error.
find :: ApiError -> params -> Statement params (Maybe a) -> Database a
find missing params statement = query params statement >>= maybe (throwError missing) pure

findMarket :: Int -> Database Market
findMarket marketId = find NotFound marketId Db.selectMarket

lockOpenMarket :: Int -> Database ()
lockOpenMarket marketId = do
  status <- find NotFound marketId Db.lockMarket
  when (status /= "open") (throwError MarketClosed)
