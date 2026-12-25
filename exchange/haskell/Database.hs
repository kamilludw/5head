{-# LANGUAGE DerivingVia #-}

-- | Every statement, with the rows it takes and returns.
module Database
  ( Market (..),
    Order (..),
    Position (..),
    OpenOrder (..),
    Level (..),
    MarketFilter (..),
    NewOrder (..),
    Crossing (..),
    NewTrades (..),
    NewPositions (..),
    MarketTrades (..),
    CsvRow (..),
    marketFields,
    insertUser,
    selectBalance,
    lockBalance,
    credit,
    lockUsers,
    creditAll,
    selectMarkets,
    selectMarket,
    lockMarket,
    updateLastPrice,
    resolveMarket,
    selectLevels,
    selectMakers,
    insertOrder,
    fillMakers,
    selectOrderOwner,
    cancelOrder,
    cancelOrders,
    selectOpenOrders,
    insertTrades,
    selectLatestTrades,
    selectTradesAfter,
    addPositions,
    deletePositions,
    selectPositions,
  )
where

import Data.Aeson (Series, ToJSON (..), pairs, (.=))
import Data.Functor.Contravariant ((>$<))
import Data.Maybe (fromMaybe)
import Data.Text (Text)
import Domain (Maker (..), Trade (..))
import GHC.Generics (Generic, Generically (..))
import Hasql.Decoders qualified as D
import Hasql.Encoders qualified as E
import Hasql.Statement (Statement, preparable)

data Market = Market
  { id :: Int,
    slug :: Text,
    question :: Text,
    category :: Text,
    status :: Text,
    outcome :: Maybe Text,
    lastPrice :: Maybe Int,
    volume :: Int
  }
  deriving stock (Generic)

instance ToJSON Market where
  toEncoding = pairs . marketFields

-- | For the answers that have more fields than the market's own.
marketFields :: Market -> Series
marketFields m =
  "id" .= m.id
    <> "slug" .= m.slug
    <> "question" .= m.question
    <> "category" .= m.category
    <> "status" .= m.status
    <> "outcome" .= m.outcome
    <> "lastPrice" .= m.lastPrice
    <> "volume" .= m.volume

data Order = Order
  { id :: Int,
    marketId :: Int,
    outcome :: Text,
    price :: Int,
    qty :: Int,
    remaining :: Int,
    status :: Text
  }
  deriving stock (Generic)
  deriving (ToJSON) via Generically Order

data Position = Position {marketId :: Int, slug :: Text, yes :: Int, no :: Int, value :: Int}
  deriving stock (Generic)
  deriving (ToJSON) via Generically Position

data OpenOrder = OpenOrder {id :: Int, marketId :: Int, outcome :: Text, price :: Int, remaining :: Int}
  deriving stock (Generic)
  deriving (ToJSON) via Generically OpenOrder

data Level = Level {price :: Int, qty :: Int}
  deriving stock (Generic)
  deriving (ToJSON) via Generically Level

int4, int8 :: D.Row Int
int4 = D.column (D.nonNullable (fromIntegral <$> D.int4))
int8 = D.column (D.nonNullable (fromIntegral <$> D.int8))

text :: D.Row Text
text = D.column (D.nonNullable D.text)

maybeInt4 :: D.Row (Maybe Int)
maybeInt4 = D.column (D.nullable (fromIntegral <$> D.int4))

maybeText :: D.Row (Maybe Text)
maybeText = D.column (D.nullable D.text)

int4Param, int8Param :: E.Params Int
int4Param = E.param (E.nonNullable (fromIntegral >$< E.int4))
int8Param = E.param (E.nonNullable (fromIntegral >$< E.int8))

textParam :: E.Params Text
textParam = E.param (E.nonNullable E.text)

maybeTextParam :: E.Params (Maybe Text)
maybeTextParam = E.param (E.nullable E.text)

int4s, int8s :: E.Params [Int]
int4s = E.param (E.nonNullable (E.foldableArray (E.nonNullable (fromIntegral >$< E.int4))))
int8s = E.param (E.nonNullable (E.foldableArray (E.nonNullable (fromIntegral >$< E.int8))))

texts :: E.Params [Text]
texts = E.param (E.nonNullable (E.foldableArray (E.nonNullable E.text)))

marketColumns :: Text
marketColumns = "id, slug, question, category, status, outcome, last_price, volume"

market :: D.Row Market
market = Market <$> int4 <*> text <*> text <*> text <*> text <*> maybeText <*> maybeInt4 <*> int8

insertUser :: Statement (Text, Int) (Maybe Int)
insertUser =
  preparable
    "INSERT INTO users (name, balance) VALUES ($1, $2) ON CONFLICT (name) DO NOTHING RETURNING id"
    ((fst >$< textParam) <> (snd >$< int8Param))
    (D.rowMaybe int4)

selectBalance :: Statement Int (Maybe Int)
selectBalance = preparable "SELECT balance FROM users WHERE id = $1" int4Param (D.rowMaybe int8)

lockBalance :: Statement Int (Maybe Int)
lockBalance = preparable "SELECT balance FROM users WHERE id = $1 FOR NO KEY UPDATE" int4Param (D.rowMaybe int8)

-- | Takes the user id and the amount, and returns the new balance.
credit :: Statement (Int, Int) Int
credit =
  preparable
    "UPDATE users SET balance = balance + $2 WHERE id = $1 RETURNING balance"
    ((fst >$< int4Param) <> (snd >$< int8Param))
    (D.singleRow int8)

-- | Returns the ids once more, which nobody needs.
lockUsers :: Statement [Int] [Int]
lockUsers = preparable "SELECT id FROM users WHERE id = ANY($1::int[]) ORDER BY id FOR NO KEY UPDATE" int4s (D.rowList int4)

creditAll :: Statement ([Int], [Int]) ()
creditAll =
  preparable
    "UPDATE users u SET balance = u.balance + o.amount FROM unnest($1::int[], $2::bigint[]) AS o(id, amount) WHERE u.id = o.id"
    ((fst >$< int4s) <> (snd >$< int8s))
    D.noResult

data MarketFilter = MarketFilter {after :: Int, status :: Maybe Text, category :: Maybe Text, limit :: Int}

selectMarkets :: Statement MarketFilter [Market]
selectMarkets =
  preparable
    ( "SELECT "
        <> marketColumns
        <> " FROM markets WHERE id > $1 AND ($2::text IS NULL OR status = $2) AND ($3::text IS NULL OR category = $3) ORDER BY id LIMIT $4"
    )
    (((.after) >$< int4Param) <> ((.status) >$< maybeTextParam) <> ((.category) >$< maybeTextParam) <> ((.limit) >$< int8Param))
    (D.rowList market)

selectMarket :: Statement Int (Maybe Market)
selectMarket = preparable ("SELECT " <> marketColumns <> " FROM markets WHERE id = $1") int4Param (D.rowMaybe market)

-- | Returns the market's status.
lockMarket :: Statement Int (Maybe Text)
lockMarket = preparable "SELECT status FROM markets WHERE id = $1 FOR NO KEY UPDATE" int4Param (D.rowMaybe text)

data MarketTrades = MarketTrades {marketId :: Int, lastPrice :: Int, filled :: Int}

updateLastPrice :: Statement MarketTrades ()
updateLastPrice =
  preparable
    "UPDATE markets SET last_price = $2, volume = volume + $3 WHERE id = $1"
    (((.marketId) >$< int4Param) <> ((.lastPrice) >$< int4Param) <> ((.filled) >$< int8Param))
    D.noResult

resolveMarket :: Statement (Int, Text) Market
resolveMarket =
  preparable
    ("UPDATE markets SET status = 'resolved', outcome = $2 WHERE id = $1 RETURNING " <> marketColumns)
    ((fst >$< int4Param) <> (snd >$< textParam))
    (D.singleRow market)

-- | The levels of both sides of the book with their outcome, best first.
selectLevels :: Statement Int [(Text, Level)]
selectLevels =
  preparable
    "SELECT outcome, price, sum(remaining)::int AS qty FROM orders WHERE market_id = $1 AND status = 'open' GROUP BY outcome, price ORDER BY price DESC"
    int4Param
    (D.rowList ((,) <$> text <*> (Level <$> int4 <*> int4)))

data Crossing = Crossing {marketId :: Int, outcome :: Text, minPrice :: Int, takerId :: Int, limit :: Int}

selectMakers :: Statement Crossing [Maker]
selectMakers =
  preparable
    "SELECT id, user_id, price, remaining FROM orders WHERE market_id = $1 AND outcome = $2 AND status = 'open' AND price >= $3 AND user_id <> $4 ORDER BY price DESC, id LIMIT $5"
    ( ((.marketId) >$< int4Param)
        <> ((.outcome) >$< textParam)
        <> ((.minPrice) >$< int4Param)
        <> ((.takerId) >$< int4Param)
        <> ((.limit) >$< int8Param)
    )
    (D.rowList (Maker <$> int4 <*> int4 <*> int4 <*> int4))

data NewOrder = NewOrder
  { marketId :: Int,
    userId :: Int,
    outcome :: Text,
    price :: Int,
    qty :: Int,
    remaining :: Int,
    status :: Text
  }

insertOrder :: Statement NewOrder Int
insertOrder =
  preparable
    "INSERT INTO orders (market_id, user_id, outcome, price, qty, remaining, status) VALUES ($1, $2, $3, $4, $5, $6, $7) RETURNING id"
    ( ((.marketId) >$< int4Param)
        <> ((.userId) >$< int4Param)
        <> ((.outcome) >$< textParam)
        <> ((.price) >$< int4Param)
        <> ((.qty) >$< int4Param)
        <> ((.remaining) >$< int4Param)
        <> ((.status) >$< textParam)
    )
    (D.singleRow int4)

-- | Takes the makers' order ids and the quantity filled of each.
fillMakers :: Statement ([Int], [Int]) ()
fillMakers =
  preparable
    "UPDATE orders o SET remaining = o.remaining - f.qty, status = CASE WHEN o.remaining = f.qty THEN 'filled' ELSE 'open' END FROM unnest($1::int[], $2::int[]) AS f(id, qty) WHERE o.id = f.id"
    ((fst >$< int4s) <> (snd >$< int4s))
    D.noResult

-- | Returns the market id and the user id.
selectOrderOwner :: Statement Int (Maybe (Int, Int))
selectOrderOwner =
  preparable "SELECT market_id, user_id FROM orders WHERE id = $1" int4Param (D.rowMaybe ((,) <$> int4 <*> int4))

cancelOrder :: Statement Int (Maybe Order)
cancelOrder =
  preparable
    "UPDATE orders SET status = 'cancelled' WHERE id = $1 AND status = 'open' RETURNING id, market_id, outcome, price, qty, remaining, status"
    int4Param
    (D.rowMaybe (Order <$> int4 <*> int4 <*> text <*> int4 <*> int4 <*> int4 <*> text))

-- | Cancels a market's open orders and returns each one's user id and escrow.
cancelOrders :: Statement Int [(Int, Int)]
cancelOrders =
  preparable
    "UPDATE orders SET status = 'cancelled' WHERE market_id = $1 AND status = 'open' RETURNING user_id, price * remaining AS amount"
    int4Param
    (D.rowList ((,) <$> int4 <*> int4))

selectOpenOrders :: Statement Int [OpenOrder]
selectOpenOrders =
  preparable
    "SELECT id, market_id, outcome, price, remaining FROM orders WHERE user_id = $1 AND status = 'open' ORDER BY id DESC"
    int4Param
    (D.rowList (OpenOrder <$> int4 <*> int4 <*> text <*> int4 <*> int4))

data NewTrades = NewTrades
  { marketId :: Int,
    takerOrderId :: Int,
    takerId :: Int,
    takerOutcome :: Text,
    makerOrderIds :: [Int],
    makerIds :: [Int],
    yesPrices :: [Int],
    quantities :: [Int]
  }

-- | Returns the new ids in the order of the arrays.
insertTrades :: Statement NewTrades [Int]
insertTrades =
  preparable
    "INSERT INTO trades (market_id, maker_order_id, taker_order_id, maker_id, taker_id, taker_outcome, yes_price, qty) SELECT $1, f.maker_order_id, $2, f.maker_id, $3, $4, f.yes_price, f.qty FROM unnest($5::int[], $6::int[], $7::int[], $8::int[]) WITH ORDINALITY AS f(maker_order_id, maker_id, yes_price, qty, n) ORDER BY f.n RETURNING id"
    ( ((.marketId) >$< int4Param)
        <> ((.takerOrderId) >$< int4Param)
        <> ((.takerId) >$< int4Param)
        <> ((.takerOutcome) >$< textParam)
        <> ((.makerOrderIds) >$< int4s)
        <> ((.makerIds) >$< int4s)
        <> ((.yesPrices) >$< int4s)
        <> ((.quantities) >$< int4s)
    )
    (D.rowList int4)

-- | Newest first.
selectLatestTrades :: Statement Int [Trade]
selectLatestTrades =
  preparable
    "SELECT yes_price, qty, maker_id, taker_id, taker_outcome, extract(epoch FROM created_at)::int AS t FROM trades WHERE market_id = $1 ORDER BY id DESC LIMIT 2000"
    int4Param
    (D.rowList (Trade <$> int4 <*> int4 <*> int4 <*> int4 <*> ((== "yes") <$> text) <*> int4))

data CsvRow = CsvRow {id :: Int, yesPrice :: Int, qty :: Int, makerId :: Int, takerId :: Int, time :: Int}

-- | Takes the market id and the trade id to continue after.
selectTradesAfter :: Statement (Int, Int) [CsvRow]
selectTradesAfter =
  preparable
    "SELECT id, yes_price, qty, maker_id, taker_id, extract(epoch FROM created_at)::int AS t FROM trades WHERE market_id = $1 AND id > $2 ORDER BY id LIMIT 1000"
    ((fst >$< int4Param) <> (snd >$< int4Param))
    (D.rowList (CsvRow <$> int4 <*> int4 <*> int4 <*> int4 <*> int4 <*> int4))

data NewPositions = NewPositions {marketId :: Int, userIds :: [Int], outcomes :: [Text], quantities :: [Int]}

addPositions :: Statement NewPositions ()
addPositions =
  preparable
    "INSERT INTO positions (user_id, market_id, yes_qty, no_qty) SELECT f.user_id, $1, sum(CASE WHEN f.outcome = 'yes' THEN f.qty ELSE 0 END), sum(CASE WHEN f.outcome = 'no' THEN f.qty ELSE 0 END) FROM unnest($2::int[], $3::text[], $4::int[]) AS f(user_id, outcome, qty) GROUP BY f.user_id ON CONFLICT (user_id, market_id) DO UPDATE SET yes_qty = positions.yes_qty + excluded.yes_qty, no_qty = positions.no_qty + excluded.no_qty"
    (((.marketId) >$< int4Param) <> ((.userIds) >$< int4s) <> ((.outcomes) >$< texts) <> ((.quantities) >$< int4s))
    D.noResult

-- | Returns the user id and the YES and NO contracts of each.
deletePositions :: Statement Int [(Int, Int, Int)]
deletePositions =
  preparable
    "DELETE FROM positions WHERE market_id = $1 RETURNING user_id, yes_qty, no_qty"
    int4Param
    (D.rowList ((,,) <$> int4 <*> int8 <*> int8))

selectPositions :: Statement Int [Position]
selectPositions =
  preparable
    "SELECT p.market_id, m.slug, p.yes_qty, p.no_qty, m.last_price FROM positions p JOIN markets m ON m.id = p.market_id WHERE p.user_id = $1 ORDER BY p.market_id"
    int4Param
    (D.rowList (position <$> int4 <*> text <*> int8 <*> int8 <*> maybeInt4))
  where
    position marketId slug yes no lastPrice = Position {marketId, slug, yes, no, value = yes * price + no * (100 - price)}
      where
        price = fromMaybe 50 lastPrice
