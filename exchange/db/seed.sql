-- Deterministic: no random(), no now(). 1000 users, 200 markets, 100k trades (markets 1-50), 100 open orders per market.
CREATE FUNCTION h(i int, salt int, n int) RETURNS int LANGUAGE sql IMMUTABLE
  AS $$ SELECT (('x' || substr(md5(i || ':' || salt), 1, 7))::bit(28)::int) % n $$;

INSERT INTO users (id, name, balance)
SELECT i, 'trader-' || i, 100000000 FROM generate_series(1, 1000) i;

INSERT INTO markets (id, slug, question, category)
SELECT i, 'market-' || i,
       'Will thing "' || i || '" happen before the end of the year? (café édition №' || i || ')',
       (ARRAY['politics', 'sport', 'science', 'tech', 'culture'])[1 + i % 5]
FROM generate_series(1, 200) i;

CREATE TEMP TABLE t AS
SELECT i AS id,
       1 + (i - 1) % 50 AS market_id,
       1 + h(i, 1, 1000) AS maker_id,
       1 + (h(i, 1, 1000) + 1 + h(i, 2, 999)) % 1000 AS taker_id,
       CASE WHEN h(i, 3, 2) = 0 THEN 'yes' ELSE 'no' END AS taker_outcome,
       50 + round(20 * sin(i / 3000.0 + i % 50))::int + h(i, 4, 5) - 2 AS yes_price,
       1 + h(i, 5, 20) AS qty
FROM generate_series(1, 100000) i;

INSERT INTO orders (id, market_id, user_id, outcome, price, qty, remaining, status)
SELECT 2 * id - 1, market_id, maker_id,
       CASE taker_outcome WHEN 'yes' THEN 'no' ELSE 'yes' END,
       CASE taker_outcome WHEN 'yes' THEN 100 - yes_price ELSE yes_price END, qty, 0, 'filled' FROM t
UNION ALL
SELECT 2 * id, market_id, taker_id, taker_outcome,
       CASE taker_outcome WHEN 'yes' THEN yes_price ELSE 100 - yes_price END, qty, 0, 'filled' FROM t;

INSERT INTO trades (id, market_id, maker_order_id, taker_order_id, maker_id, taker_id, taker_outcome, yes_price, qty, created_at)
SELECT id, market_id, 2 * id - 1, 2 * id, maker_id, taker_id, taker_outcome, yes_price, qty,
       timestamptz '2026-12-01 00:00:00Z' + id * interval '10 seconds' FROM t;

-- Both sides bid at most 48, so the seeded book is never crossed.
INSERT INTO orders (id, market_id, user_id, outcome, price, qty, remaining, status)
SELECT 200000 + i, 1 + (i - 1) / 100, 1 + h(i, 6, 1000),
       CASE WHEN i % 2 = 0 THEN 'yes' ELSE 'no' END, 48 - (i / 2) % 20, q, q, 'open'
FROM generate_series(1, 20000) i, LATERAL (SELECT 10 + h(i, 7, 100) AS q);

INSERT INTO positions (user_id, market_id, yes_qty, no_qty)
SELECT user_id, market_id, sum(qty) FILTER (WHERE outcome = 'yes'), sum(qty) FILTER (WHERE outcome = 'no')
FROM (SELECT user_id, market_id, outcome, qty FROM orders WHERE status = 'filled'
      UNION ALL SELECT DISTINCT user_id, market_id, o, 0 FROM orders, unnest(ARRAY['yes', 'no']) o WHERE status = 'filled')
GROUP BY user_id, market_id;

UPDATE users u SET balance = balance - spent
FROM (SELECT user_id, sum(price::bigint * qty) AS spent FROM orders GROUP BY user_id) s WHERE s.user_id = u.id;

UPDATE markets m SET volume = v.volume, last_price = v.last_price
FROM (SELECT market_id, sum(qty) AS volume, (array_agg(yes_price ORDER BY id DESC))[1] AS last_price
      FROM trades GROUP BY market_id) v WHERE v.market_id = m.id;

DROP FUNCTION h;

SELECT setval(pg_get_serial_sequence(t, 'id'), n)
FROM (VALUES ('users', 1000), ('markets', 200), ('orders', 220000), ('trades', 100000)) s(t, n);

CREATE INDEX orders_book ON orders (market_id, outcome, price DESC, id) WHERE status = 'open';
CREATE INDEX orders_open_by_user ON orders (user_id, id DESC) WHERE status = 'open';
CREATE INDEX trades_by_market ON trades (market_id, id);
CREATE INDEX positions_by_market ON positions (market_id);
CREATE EXTENSION pg_stat_statements;
