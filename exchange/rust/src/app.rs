use std::collections::HashMap;
use std::fmt::Write;
use std::sync::Arc;

use axum::body::{Body, Bytes};
use axum::extract::{Path, Query, State};
use axum::http::{HeaderMap, StatusCode, header};
use axum::response::{IntoResponse, Response};
use axum::routing::{delete, get, post};
use axum::{Json, Router};
use deadpool_postgres::{GenericClient, Pool};
use futures_util::stream;
use serde::de::DeserializeOwned;
use serde::{Deserialize, Serialize};
use tokio_postgres::Row;
use tokio_postgres::types::ToSql;

use crate::auth::{parse_digits, parse_id, sign_token, verify_token};
use crate::domain::{Analytics, Maker, Outcome, Simulation, Trade, analyse, match_order, payouts, simulate};
use crate::error::ApiError;

type Result<T> = std::result::Result<T, ApiError>;
type Params<'a> = &'a [&'a (dyn ToSql + Sync)];
type QueryMap = Query<HashMap<String, String>>;

const NEW_USER_BALANCE: i64 = 1_000_000;

macro_rules! market_columns {
    () => {
        "id, slug, question, category, status, outcome, last_price, volume"
    };
}

pub struct App {
    pub db: Pool,
    pub secret: Vec<u8>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Market {
    id: i32,
    slug: String,
    question: String,
    category: String,
    status: String,
    outcome: Option<String>,
    last_price: Option<i32>,
    volume: i64,
}

impl From<&Row> for Market {
    fn from(row: &Row) -> Self {
        Self {
            id: row.get(0),
            slug: row.get(1),
            question: row.get(2),
            category: row.get(3),
            status: row.get(4),
            outcome: row.get(5),
            last_price: row.get(6),
            volume: row.get(7),
        }
    }
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Order {
    id: i32,
    market_id: i32,
    outcome: String,
    price: i32,
    qty: i32,
    remaining: i32,
    status: String,
}

pub fn router(app: App) -> Router {
    Router::new()
        .route("/healthz", get(healthz))
        .route("/users", post(create_user))
        .route("/markets", get(list_markets))
        .route("/markets/{id}", get(get_market))
        .route("/markets/{id}/orders", post(place_order))
        .route("/orders/{id}", delete(cancel_order))
        .route("/me/portfolio", get(portfolio))
        .route("/markets/{id}/analytics", get(analytics))
        .route("/markets/{id}/simulate", post(run_simulation))
        .route("/markets/{id}/resolve", post(resolve_market))
        .route("/markets/{id}/trades.csv", get(export_trades))
        .fallback(async || ApiError::NotFound)
        .method_not_allowed_fallback(async || ApiError::NotFound)
        .with_state(Arc::new(app))
}

#[derive(Serialize)]
struct Health {
    ok: bool,
}

async fn healthz() -> Json<Health> {
    Json(Health { ok: true })
}

#[derive(Deserialize)]
struct NewUser {
    name: String,
}

#[derive(Serialize)]
struct CreatedUser {
    id: i32,
    name: String,
    balance: i64,
    token: String,
}

async fn create_user(State(app): State<Arc<App>>, body: Bytes) -> Result<(StatusCode, Json<CreatedUser>)> {
    let NewUser { name } = parse_body(&body)?;
    let allowed = |b: u8| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'_' || b == b'-';
    if !(1..=40).contains(&name.len()) || !name.bytes().all(allowed) {
        return Err(ApiError::BadRequest);
    }
    let db = app.db.get().await?;
    let user = query_opt(
        &db,
        "INSERT INTO users (name, balance) VALUES ($1, $2) ON CONFLICT (name) DO NOTHING RETURNING id",
        &[&name, &NEW_USER_BALANCE],
    )
    .await?
    .ok_or(ApiError::NameTaken)?;
    let id = user.get(0);
    let token = sign_token(&app.secret, id);
    Ok((StatusCode::CREATED, Json(CreatedUser { id, name, balance: NEW_USER_BALANCE, token })))
}

#[derive(Serialize)]
struct MarketPage {
    markets: Vec<Market>,
    next: Option<i32>,
}

async fn list_markets(State(app): State<Arc<App>>, Query(params): QueryMap) -> Result<Json<MarketPage>> {
    let status = params.get("status");
    if status.is_some_and(|s| s != "open" && s != "resolved") {
        return Err(ApiError::BadRequest);
    }
    let after = query_int(&params, "after", 0, 0, 999_999_999)?;
    let limit = i64::from(query_int(&params, "limit", 20, 1, 100)?);
    let db = app.db.get().await?;
    let rows = query(
        &db,
        concat!(
            "SELECT ",
            market_columns!(),
            " FROM markets WHERE id > $1 AND ($2::text IS NULL OR status = $2) AND ($3::text IS NULL OR category = $3) ORDER BY id LIMIT $4"
        ),
        &[&after, &status, &params.get("category"), &limit],
    )
    .await?;
    let markets: Vec<Market> = rows.iter().map(Market::from).collect();
    let next = if markets.len() as i64 == limit { markets.last().map(|m| m.id) } else { None };
    Ok(Json(MarketPage { markets, next }))
}

#[derive(Serialize)]
struct Level {
    price: i32,
    qty: i32,
}

#[derive(Default, Serialize)]
struct Book {
    yes: Vec<Level>,
    no: Vec<Level>,
}

#[derive(Serialize)]
struct MarketWithBook {
    #[serde(flatten)]
    market: Market,
    book: Book,
}

async fn get_market(State(app): State<Arc<App>>, Path(id): Path<String>) -> Result<Json<MarketWithBook>> {
    let id = path_id(&id)?;
    let db = app.db.get().await?;
    let market = find_market(&db, id).await?;
    let rows = query(
        &db,
        "SELECT outcome, price, sum(remaining)::int AS qty FROM orders WHERE market_id = $1 AND status = 'open' GROUP BY outcome, price ORDER BY price DESC",
        &[&id],
    )
    .await?;
    let mut book = Book::default();
    for row in &rows {
        let side = if row.get::<_, &str>(0) == "yes" { &mut book.yes } else { &mut book.no };
        if side.len() < 10 {
            side.push(Level { price: row.get(1), qty: row.get(2) });
        }
    }
    Ok(Json(MarketWithBook { market, book }))
}

#[derive(Deserialize)]
struct NewOrder {
    outcome: Outcome,
    price: i32,
    qty: i32,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct FillView {
    trade_id: i32,
    price: i32,
    qty: i32,
}

#[derive(Serialize)]
struct PlacedOrder {
    order: Order,
    fills: Vec<FillView>,
    balance: i64,
}

async fn place_order(
    State(app): State<Arc<App>>,
    Path(id): Path<String>,
    headers: HeaderMap,
    body: Bytes,
) -> Result<(StatusCode, Json<PlacedOrder>)> {
    let user_id = require_user(&app, &headers)?;
    let market_id = path_id(&id)?;
    let NewOrder { outcome, price, qty } = parse_body(&body)?;
    if !(1..=99).contains(&price) || !(1..=10_000).contains(&qty) {
        return Err(ApiError::BadRequest);
    }

    let mut db = app.db.get().await?;
    // Dropping the transaction on an early return rolls it back.
    let tx = db.transaction().await?;
    lock_open_market(&tx, market_id).await?;
    let user = query_opt(&tx, "SELECT balance FROM users WHERE id = $1 FOR NO KEY UPDATE", &[&user_id])
        .await?
        .ok_or(ApiError::Unauthorized)?;
    if i64::from(price * qty) > user.get(0) {
        return Err(ApiError::InsufficientFunds);
    }

    // Every maker has at least 1 remaining, so `qty` makers always suffice.
    let makers = query(
        &tx,
        "SELECT id, user_id, price, remaining FROM orders WHERE market_id = $1 AND outcome = $2 AND status = 'open' AND price >= $3 AND user_id <> $4 ORDER BY price DESC, id LIMIT $5",
        &[&market_id, &outcome.opposite().as_str(), &(100 - price), &user_id, &i64::from(qty)],
    )
    .await?;
    let makers = makers.iter().map(|row| Maker {
        order_id: row.get(0),
        user_id: row.get(1),
        price: row.get(2),
        remaining: row.get(3),
    });
    let matched = match_order(price, qty, makers);
    let (fills, remaining) = (matched.fills, matched.remaining);
    let status = if remaining == 0 { "filled" } else { "open" };
    let order_id: i32 = query_one(
        &tx,
        "INSERT INTO orders (market_id, user_id, outcome, price, qty, remaining, status) VALUES ($1, $2, $3, $4, $5, $6, $7) RETURNING id",
        &[&market_id, &user_id, &outcome.as_str(), &price, &qty, &remaining, &status],
    )
    .await?
    .get(0);

    let mut views = Vec::with_capacity(fills.len());
    if !fills.is_empty() {
        let maker_order_ids: Vec<i32> = fills.iter().map(|f| f.maker.order_id).collect();
        let mut user_ids: Vec<i32> = fills.iter().map(|f| f.maker.user_id).collect();
        let mut quantities: Vec<i32> = fills.iter().map(|f| f.qty).collect();
        let yes_prices: Vec<i32> =
            fills.iter().map(|f| if outcome == Outcome::Yes { f.taker_price } else { f.maker.price }).collect();
        execute(
            &tx,
            "UPDATE orders o SET remaining = o.remaining - f.qty, status = CASE WHEN o.remaining = f.qty THEN 'filled' ELSE 'open' END FROM unnest($1::int[], $2::int[]) AS f(id, qty) WHERE o.id = f.id",
            &[&maker_order_ids, &quantities],
        )
        .await?;
        let trades = query(
            &tx,
            "INSERT INTO trades (market_id, maker_order_id, taker_order_id, maker_id, taker_id, taker_outcome, yes_price, qty) SELECT $1, f.maker_order_id, $2, f.maker_id, $3, $4, f.yes_price, f.qty FROM unnest($5::int[], $6::int[], $7::int[], $8::int[]) WITH ORDINALITY AS f(maker_order_id, maker_id, yes_price, qty, n) ORDER BY f.n RETURNING id",
            &[&market_id, &order_id, &user_id, &outcome.as_str(), &maker_order_ids, &user_ids, &yes_prices, &quantities],
        )
        .await?;
        views.extend(fills.iter().zip(&trades).map(|(fill, trade)| FillView {
            trade_id: trade.get(0),
            price: fill.taker_price,
            qty: fill.qty,
        }));
        let filled = qty - remaining;
        let mut outcomes = vec![outcome.opposite().as_str(); fills.len()];
        user_ids.push(user_id);
        outcomes.push(outcome.as_str());
        quantities.push(filled);
        execute(
            &tx,
            "INSERT INTO positions (user_id, market_id, yes_qty, no_qty) SELECT f.user_id, $1, sum(CASE WHEN f.outcome = 'yes' THEN f.qty ELSE 0 END), sum(CASE WHEN f.outcome = 'no' THEN f.qty ELSE 0 END) FROM unnest($2::int[], $3::text[], $4::int[]) AS f(user_id, outcome, qty) GROUP BY f.user_id ON CONFLICT (user_id, market_id) DO UPDATE SET yes_qty = positions.yes_qty + excluded.yes_qty, no_qty = positions.no_qty + excluded.no_qty",
            &[&market_id, &user_ids, &outcomes, &quantities],
        )
        .await?;
        execute(
            &tx,
            "UPDATE markets SET last_price = $2, volume = volume + $3 WHERE id = $1",
            &[&market_id, &yes_prices.last(), &i64::from(filled)],
        )
        .await?;
    }
    let balance = credit(&tx, user_id, -i64::from(matched.spent)).await?;
    tx.commit().await?;

    let order = Order {
        id: order_id,
        market_id,
        outcome: outcome.as_str().into(),
        price,
        qty,
        remaining,
        status: status.into(),
    };
    Ok((StatusCode::CREATED, Json(PlacedOrder { order, fills: views, balance })))
}

#[derive(Serialize)]
struct CancelledOrder {
    order: Order,
    balance: i64,
}

async fn cancel_order(
    State(app): State<Arc<App>>,
    Path(id): Path<String>,
    headers: HeaderMap,
) -> Result<Json<CancelledOrder>> {
    let user_id = require_user(&app, &headers)?;
    let order_id = path_id(&id)?;
    let mut db = app.db.get().await?;
    let tx = db.transaction().await?;
    let found = query_opt(&tx, "SELECT market_id, user_id FROM orders WHERE id = $1", &[&order_id])
        .await?
        .ok_or(ApiError::NotFound)?;
    if found.get::<_, i32>(1) != user_id {
        return Err(ApiError::Forbidden);
    }
    let market_id: i32 = found.get(0);
    execute(&tx, "SELECT status FROM markets WHERE id = $1 FOR NO KEY UPDATE", &[&market_id]).await?;
    let row = query_opt(
        &tx,
        "UPDATE orders SET status = 'cancelled' WHERE id = $1 AND status = 'open' RETURNING id, market_id, outcome, price, qty, remaining, status",
        &[&order_id],
    )
    .await?
    .ok_or(ApiError::OrderNotOpen)?;
    let order = Order {
        id: row.get(0),
        market_id: row.get(1),
        outcome: row.get(2),
        price: row.get(3),
        qty: row.get(4),
        remaining: row.get(5),
        status: row.get(6),
    };
    let balance = credit(&tx, user_id, i64::from(order.price * order.remaining)).await?;
    tx.commit().await?;
    Ok(Json(CancelledOrder { order, balance }))
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Position {
    market_id: i32,
    slug: String,
    yes: i64,
    no: i64,
    value: i64,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct OpenOrder {
    id: i32,
    market_id: i32,
    outcome: String,
    price: i32,
    remaining: i32,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Portfolio {
    balance: i64,
    equity: i64,
    positions: Vec<Position>,
    open_orders: Vec<OpenOrder>,
}

async fn portfolio(State(app): State<Arc<App>>, headers: HeaderMap) -> Result<Json<Portfolio>> {
    let user_id = require_user(&app, &headers)?;
    let db = app.db.get().await?;
    let balance: i64 = query_opt(&db, "SELECT balance FROM users WHERE id = $1", &[&user_id])
        .await?
        .ok_or(ApiError::Unauthorized)?
        .get(0);
    let position_rows = query(
        &db,
        "SELECT p.market_id, m.slug, p.yes_qty, p.no_qty, m.last_price FROM positions p JOIN markets m ON m.id = p.market_id WHERE p.user_id = $1 ORDER BY p.market_id",
        &[&user_id],
    )
    .await?;
    let order_rows = query(
        &db,
        "SELECT id, market_id, outcome, price, remaining FROM orders WHERE user_id = $1 AND status = 'open' ORDER BY id DESC",
        &[&user_id],
    )
    .await?;
    let positions: Vec<Position> = position_rows
        .iter()
        .map(|row| {
            let (yes, no): (i64, i64) = (row.get(2), row.get(3));
            let last = i64::from(row.get::<_, Option<i32>>(4).unwrap_or(50));
            Position { market_id: row.get(0), slug: row.get(1), yes, no, value: yes * last + no * (100 - last) }
        })
        .collect();
    let open_orders: Vec<OpenOrder> = order_rows
        .iter()
        .map(|row| OpenOrder {
            id: row.get(0),
            market_id: row.get(1),
            outcome: row.get(2),
            price: row.get(3),
            remaining: row.get(4),
        })
        .collect();
    let equity = balance
        + positions.iter().map(|p| p.value).sum::<i64>()
        + open_orders.iter().map(|o| i64::from(o.price * o.remaining)).sum::<i64>();
    Ok(Json(Portfolio { balance, equity, positions, open_orders }))
}

async fn analytics(
    State(app): State<Arc<App>>,
    Path(id): Path<String>,
    Query(params): QueryMap,
) -> Result<Json<Analytics>> {
    let id = path_id(&id)?;
    let bucket = query_int(&params, "bucket", 3600, 1, 86_400)?;
    let db = app.db.get().await?;
    find_market(&db, id).await?;
    let rows = query(
        &db,
        "SELECT yes_price, qty, maker_id, taker_id, taker_outcome, extract(epoch FROM created_at)::int AS t FROM trades WHERE market_id = $1 ORDER BY id DESC LIMIT 2000",
        &[&id],
    )
    .await?;
    let trades: Vec<Trade> = rows
        .iter()
        .rev()
        .map(|row| Trade {
            yes_price: row.get(0),
            qty: row.get(1),
            maker_id: row.get(2),
            taker_id: row.get(3),
            taker_is_yes: row.get::<_, &str>(4) == "yes",
            t: row.get(5),
        })
        .collect();
    Ok(Json(analyse(&trades, bucket)))
}

#[derive(Deserialize)]
struct SimulationRequest {
    paths: u32,
    steps: u32,
    seed: u32,
}

async fn run_simulation(State(app): State<Arc<App>>, Path(id): Path<String>, body: Bytes) -> Result<Json<Simulation>> {
    let id = path_id(&id)?;
    let SimulationRequest { paths, steps, seed } = parse_body(&body)?;
    if !(1..=100_000).contains(&paths) || !(1..=1000).contains(&steps) {
        return Err(ApiError::BadRequest);
    }
    let market = find_market(&app.db.get().await?, id).await?;
    Ok(Json(simulate(market.last_price.unwrap_or(50), paths, steps, seed)))
}

#[derive(Deserialize)]
struct Resolution {
    outcome: Outcome,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct ResolvedMarket {
    market: Market,
    paid_users: usize,
    paid_total: i64,
}

async fn resolve_market(
    State(app): State<Arc<App>>,
    Path(id): Path<String>,
    headers: HeaderMap,
    body: Bytes,
) -> Result<Json<ResolvedMarket>> {
    if require_user(&app, &headers)? != 0 {
        return Err(ApiError::Forbidden);
    }
    let id = path_id(&id)?;
    let Resolution { outcome } = parse_body(&body)?;
    let mut db = app.db.get().await?;
    let tx = db.transaction().await?;
    lock_open_market(&tx, id).await?;
    let refunds = query(
        &tx,
        "UPDATE orders SET status = 'cancelled' WHERE market_id = $1 AND status = 'open' RETURNING user_id, price * remaining AS amount",
        &[&id],
    )
    .await?;
    let positions =
        query(&tx, "DELETE FROM positions WHERE market_id = $1 RETURNING user_id, yes_qty, no_qty", &[&id]).await?;
    let winning_column = if outcome == Outcome::Yes { 1 } else { 2 };
    let owed = payouts(
        refunds
            .iter()
            .map(|row| (row.get(0), i64::from(row.get::<_, i32>(1))))
            .chain(positions.iter().map(|row| (row.get(0), 100 * row.get::<_, i64>(winning_column)))),
    );
    let (user_ids, amounts): (Vec<i32>, Vec<i64>) = owed.into_iter().unzip();
    execute(&tx, "SELECT id FROM users WHERE id = ANY($1::int[]) ORDER BY id FOR NO KEY UPDATE", &[&user_ids]).await?;
    execute(
        &tx,
        "UPDATE users u SET balance = u.balance + o.amount FROM unnest($1::int[], $2::bigint[]) AS o(id, amount) WHERE u.id = o.id",
        &[&user_ids, &amounts],
    )
    .await?;
    let row = query_one(
        &tx,
        concat!("UPDATE markets SET status = 'resolved', outcome = $2 WHERE id = $1 RETURNING ", market_columns!()),
        &[&id, &outcome.as_str()],
    )
    .await?;
    tx.commit().await?;
    Ok(Json(ResolvedMarket {
        market: Market::from(&row),
        paid_users: user_ids.len(),
        paid_total: amounts.iter().sum(),
    }))
}

async fn export_trades(State(app): State<Arc<App>>, Path(id): Path<String>) -> Result<Response> {
    let id = path_id(&id)?;
    find_market(&app.db.get().await?, id).await?;
    let header = "id,yes_price,qty,maker_id,taker_id,ts\n".to_owned();
    // State: the text to send before the next batch, and the last id sent, or None when done.
    let chunks = stream::try_unfold((Some(header), Some(0)), move |(pending, after)| {
        let app = Arc::clone(&app);
        async move {
            if let Some(text) = pending {
                return Ok(Some((text, (None, after))));
            }
            let Some(after) = after else { return Ok(None) };
            let (text, last) = csv_batch(&app.db, id, after).await?;
            Ok::<_, axum::BoxError>(if text.is_empty() { None } else { Some((text, (None, last))) })
        }
    });
    Ok(([(header::CONTENT_TYPE, "text/csv")], Body::from_stream(chunks)).into_response())
}

/// The next 1000 trades as CSV, and the id to continue from if there may be more.
async fn csv_batch(
    pool: &Pool,
    market_id: i32,
    after: i32,
) -> std::result::Result<(String, Option<i32>), axum::BoxError> {
    let db = pool.get().await?;
    let statement = db
        .prepare_cached("SELECT id, yes_price, qty, maker_id, taker_id, extract(epoch FROM created_at)::int AS t FROM trades WHERE market_id = $1 AND id > $2 ORDER BY id LIMIT 1000")
        .await?;
    let rows = db.query(&statement, &[&market_id, &after]).await?;
    let mut text = String::new();
    for row in &rows {
        let [id, yes_price, qty, maker_id, taker_id, t]: [i32; 6] = std::array::from_fn(|i| row.get(i));
        writeln!(text, "{id},{yes_price},{qty},{maker_id},{taker_id},{t}")?;
    }
    let last = if rows.len() < 1000 { None } else { rows.last().map(|row| row.get(0)) };
    Ok((text, last))
}

fn require_user(app: &App, headers: &HeaderMap) -> Result<i32> {
    headers
        .get(header::AUTHORIZATION)
        .and_then(|value| value.to_str().ok())
        .and_then(|value| verify_token(&app.secret, value))
        .ok_or(ApiError::Unauthorized)
}

fn path_id(raw: &str) -> Result<i32> {
    parse_id(raw).ok_or(ApiError::NotFound)
}

fn query_int(params: &HashMap<String, String>, name: &str, fallback: i32, min: i32, max: i32) -> Result<i32> {
    let Some(raw) = params.get(name) else { return Ok(fallback) };
    parse_digits(raw).filter(|n| (min..=max).contains(n)).ok_or(ApiError::BadRequest)
}

fn parse_body<T: DeserializeOwned>(body: &[u8]) -> Result<T> {
    // serde would also fill a struct from a JSON array, by position.
    if body.trim_ascii_start().first() != Some(&b'{') {
        return Err(ApiError::BadRequest);
    }
    serde_json::from_slice(body).map_err(|_| ApiError::BadRequest)
}

async fn find_market(db: &impl GenericClient, id: i32) -> Result<Market> {
    query_opt(db, concat!("SELECT ", market_columns!(), " FROM markets WHERE id = $1"), &[&id])
        .await?
        .as_ref()
        .map(Market::from)
        .ok_or(ApiError::NotFound)
}

async fn lock_open_market(tx: &impl GenericClient, id: i32) -> Result<()> {
    let market = query_opt(tx, "SELECT status FROM markets WHERE id = $1 FOR NO KEY UPDATE", &[&id])
        .await?
        .ok_or(ApiError::NotFound)?;
    if market.get::<_, &str>(0) != "open" {
        return Err(ApiError::MarketClosed);
    }
    Ok(())
}

async fn credit(tx: &impl GenericClient, user_id: i32, amount: i64) -> Result<i64> {
    let user =
        query_one(tx, "UPDATE users SET balance = balance + $2 WHERE id = $1 RETURNING balance", &[&user_id, &amount])
            .await?;
    Ok(user.get(0))
}

async fn query(db: &impl GenericClient, sql: &str, params: Params<'_>) -> Result<Vec<Row>> {
    let statement = db.prepare_cached(sql).await?;
    Ok(db.query(&statement, params).await?)
}

async fn query_opt(db: &impl GenericClient, sql: &str, params: Params<'_>) -> Result<Option<Row>> {
    let statement = db.prepare_cached(sql).await?;
    Ok(db.query_opt(&statement, params).await?)
}

async fn query_one(db: &impl GenericClient, sql: &str, params: Params<'_>) -> Result<Row> {
    let statement = db.prepare_cached(sql).await?;
    Ok(db.query_one(&statement, params).await?)
}

async fn execute(db: &impl GenericClient, sql: &str, params: Params<'_>) -> Result<u64> {
    let statement = db.prepare_cached(sql).await?;
    Ok(db.execute(&statement, params).await?)
}
