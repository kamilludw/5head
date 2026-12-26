import java.io.IOException;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.util.ArrayList;
import java.util.List;
import java.util.TreeMap;
import java.util.regex.Pattern;
import java.util.stream.IntStream;
import java.util.stream.Stream;

/** Accounts, their orders, and paying out. */
final class Trading {
    private static final Pattern NAME = Pattern.compile("[a-z0-9_-]{1,40}");
    private static final long NEW_USER_BALANCE = 1_000_000;

    record NewUser(String name) {}

    record CreatedUser(int id, String name, long balance, String token) {}

    record NewOrder(Outcome outcome, int price, int qty) {}

    record Order(int id, int marketId, String outcome, int price, int qty, int remaining, String status) {
        static Order of(ResultSet row) throws SQLException {
            return new Order(row.getInt(1), row.getInt(2), row.getString(3), row.getInt(4), row.getInt(5), row.getInt(6), row.getString(7));
        }
    }

    record Fill(int tradeId, int price, int qty) {}

    record PlacedOrder(Order order, List<Fill> fills, long balance) {}

    record CancelledOrder(Order order, long balance) {}

    record Position(int marketId, String slug, long yes, long no, long value) {
        static Position of(ResultSet row) throws SQLException {
            long yes = row.getLong(3);
            long no = row.getLong(4);
            var last = row.getObject(5, Integer.class);
            int price = last == null ? 50 : last;
            return new Position(row.getInt(1), row.getString(2), yes, no, yes * price + no * (100 - price));
        }
    }

    record OpenOrder(int id, int marketId, String outcome, int price, int remaining) {}

    record Portfolio(long balance, long equity, List<Position> positions, List<OpenOrder> openOrders) {}

    record Resolution(Outcome outcome) {}

    record ResolvedMarket(Market market, int paidUsers, long paidTotal) {}

    private record OrderOwner(int marketId, int userId) {}

    private record Holding(int userId, long amount) {}

    private final Database database;
    private final Tokens tokens;

    Trading(Database database, Tokens tokens) {
        this.database = database;
        this.tokens = tokens;
    }

    void register(Router router) {
        router.on("POST", "/users", this::createUser);
        router.on("POST", "/markets/{id}/orders", this::placeOrder);
        router.on("DELETE", "/orders/{id}", this::cancelOrder);
        router.on("GET", "/me/portfolio", this::portfolio);
        router.on("POST", "/markets/{id}/resolve", this::resolve);
    }

    private Reply createUser(Call call) throws SQLException, ApiException, IOException {
        var name = call.body(NewUser.class).name();
        if (!NAME.matcher(name).matches()) throw new ApiException(ApiException.Reason.BAD_REQUEST);
        int id = database.run(db -> db.find(
                "INSERT INTO users (name, balance) VALUES (?, ?) ON CONFLICT (name) DO NOTHING RETURNING id",
                row -> row.getInt(1), name, NEW_USER_BALANCE)
                .orElseThrow(() -> new ApiException(ApiException.Reason.NAME_TAKEN)));
        return Reply.json(201, new CreatedUser(id, name, NEW_USER_BALANCE, tokens.sign(id)));
    }

    private Reply placeOrder(Call call) throws SQLException, ApiException, IOException {
        int userId = tokens.requireUser(call);
        int marketId = call.id();
        var order = call.body(NewOrder.class);
        Call.requireRange(order.price(), 1, 99);
        Call.requireRange(order.qty(), 1, 10_000);
        return Reply.json(201, database.transaction(db -> place(db, userId, marketId, order)));
    }

    private static PlacedOrder place(Database.Session db, int userId, int marketId, NewOrder order) throws SQLException, ApiException {
        var outcome = order.outcome();
        int price = order.price();
        int qty = order.qty();
        Market.lockOpen(db, marketId);
        long balance = db.find("SELECT balance FROM users WHERE id = ? FOR NO KEY UPDATE", row -> row.getLong(1), userId)
                .orElseThrow(() -> new ApiException(ApiException.Reason.UNAUTHORIZED));
        if (price * qty > balance) throw new ApiException(ApiException.Reason.INSUFFICIENT_FUNDS);

        // Every maker has at least 1 remaining, so `qty` makers always suffice.
        var makers = db.list(
                "SELECT id, user_id, price, remaining FROM orders WHERE market_id = ? AND outcome = ? AND status = 'open' AND price >= ? AND user_id <> ? ORDER BY price DESC, id LIMIT ?",
                row -> new Matching.Maker(row.getInt(1), row.getInt(2), row.getInt(3), row.getInt(4)),
                marketId, outcome.opposite().toString(), 100 - price, userId, qty);
        var matching = Matching.of(price, qty, makers);
        int remaining = matching.remaining();
        var status = remaining == 0 ? "filled" : "open";
        int orderId = db.find(
                "INSERT INTO orders (market_id, user_id, outcome, price, qty, remaining, status) VALUES (?, ?, ?, ?, ?, ?, ?) RETURNING id",
                row -> row.getInt(1), marketId, userId, outcome.toString(), price, qty, remaining, status).orElseThrow();

        var fills = matching.fills().isEmpty() ? List.<Fill>of() : settle(db, userId, marketId, orderId, outcome, matching.fills());
        long newBalance = credit(db, userId, -matching.spent());
        return new PlacedOrder(new Order(orderId, marketId, outcome.toString(), price, qty, remaining, status), fills, newBalance);
    }

    private static List<Fill> settle(Database.Session db, int takerId, int marketId, int orderId, Outcome outcome, List<Matching.Fill> fills) throws SQLException {
        var makerOrderIds = fills.stream().mapToInt(fill -> fill.maker().orderId()).toArray();
        var makerIds = fills.stream().mapToInt(fill -> fill.maker().userId()).toArray();
        var quantities = fills.stream().mapToInt(Matching.Fill::qty).toArray();
        var yesPrices = fills.stream().mapToInt(fill -> outcome == Outcome.YES ? fill.takerPrice() : fill.maker().price()).toArray();
        db.execute(
                "UPDATE orders o SET remaining = o.remaining - f.qty, status = CASE WHEN o.remaining = f.qty THEN 'filled' ELSE 'open' END FROM unnest(?::int[], ?::int[]) AS f(id, qty) WHERE o.id = f.id",
                makerOrderIds, quantities);
        var tradeIds = db.list(
                "INSERT INTO trades (market_id, maker_order_id, taker_order_id, maker_id, taker_id, taker_outcome, yes_price, qty) SELECT ?, f.maker_order_id, ?, f.maker_id, ?, ?, f.yes_price, f.qty FROM unnest(?::int[], ?::int[], ?::int[], ?::int[]) WITH ORDINALITY AS f(maker_order_id, maker_id, yes_price, qty, n) ORDER BY f.n RETURNING id",
                row -> row.getInt(1), marketId, orderId, takerId, outcome.toString(), makerOrderIds, makerIds, yesPrices, quantities);

        int filled = IntStream.of(quantities).sum();
        var makerOutcomes = Stream.generate(outcome.opposite()::toString).limit(fills.size());
        db.execute(
                "INSERT INTO positions (user_id, market_id, yes_qty, no_qty) SELECT f.user_id, ?, sum(CASE WHEN f.outcome = 'yes' THEN f.qty ELSE 0 END), sum(CASE WHEN f.outcome = 'no' THEN f.qty ELSE 0 END) FROM unnest(?::int[], ?::text[], ?::int[]) AS f(user_id, outcome, qty) GROUP BY f.user_id ON CONFLICT (user_id, market_id) DO UPDATE SET yes_qty = positions.yes_qty + excluded.yes_qty, no_qty = positions.no_qty + excluded.no_qty",
                marketId, append(makerIds, takerId), Stream.concat(makerOutcomes, Stream.of(outcome.toString())).toArray(String[]::new), append(quantities, filled));
        db.execute("UPDATE markets SET last_price = ?, volume = volume + ? WHERE id = ?", yesPrices[yesPrices.length - 1], filled, marketId);

        return IntStream.range(0, fills.size())
                .mapToObj(i -> new Fill(tradeIds.get(i), fills.get(i).takerPrice(), fills.get(i).qty()))
                .toList();
    }

    private static int[] append(int[] numbers, int last) {
        return IntStream.concat(IntStream.of(numbers), IntStream.of(last)).toArray();
    }

    private Reply cancelOrder(Call call) throws SQLException, ApiException {
        int userId = tokens.requireUser(call);
        int orderId = call.id();
        return Reply.json(200, database.transaction(db -> {
            var owner = db.find("SELECT market_id, user_id FROM orders WHERE id = ?", row -> new OrderOwner(row.getInt(1), row.getInt(2)), orderId)
                    .orElseThrow(() -> new ApiException(ApiException.Reason.NOT_FOUND));
            if (owner.userId() != userId) throw new ApiException(ApiException.Reason.FORBIDDEN);
            db.execute("SELECT status FROM markets WHERE id = ? FOR NO KEY UPDATE", owner.marketId());
            var order = db.find(
                    "UPDATE orders SET status = 'cancelled' WHERE id = ? AND status = 'open' RETURNING id, market_id, outcome, price, qty, remaining, status",
                    Order::of, orderId)
                    .orElseThrow(() -> new ApiException(ApiException.Reason.ORDER_NOT_OPEN));
            return new CancelledOrder(order, credit(db, userId, order.price() * order.remaining()));
        }));
    }

    private Reply portfolio(Call call) throws SQLException, ApiException {
        int userId = tokens.requireUser(call);
        return Reply.json(200, database.run(db -> {
            long balance = db.find("SELECT balance FROM users WHERE id = ?", row -> row.getLong(1), userId)
                    .orElseThrow(() -> new ApiException(ApiException.Reason.UNAUTHORIZED));
            var positions = db.list(
                    "SELECT p.market_id, m.slug, p.yes_qty, p.no_qty, m.last_price FROM positions p JOIN markets m ON m.id = p.market_id WHERE p.user_id = ? ORDER BY p.market_id",
                    Position::of, userId);
            var openOrders = db.list(
                    "SELECT id, market_id, outcome, price, remaining FROM orders WHERE user_id = ? AND status = 'open' ORDER BY id DESC",
                    row -> new OpenOrder(row.getInt(1), row.getInt(2), row.getString(3), row.getInt(4), row.getInt(5)), userId);
            long value = positions.stream().mapToLong(Position::value).sum();
            long escrow = openOrders.stream().mapToLong(order -> order.price() * order.remaining()).sum();
            return new Portfolio(balance, balance + value + escrow, positions, openOrders);
        }));
    }

    private Reply resolve(Call call) throws SQLException, ApiException, IOException {
        if (tokens.requireUser(call) != 0) throw new ApiException(ApiException.Reason.FORBIDDEN);
        int id = call.id();
        var outcome = call.body(Resolution.class).outcome();
        return Reply.json(200, database.transaction(db -> {
            Market.lockOpen(db, id);
            var holdings = new ArrayList<Holding>();
            holdings.addAll(db.list(
                    "UPDATE orders SET status = 'cancelled' WHERE market_id = ? AND status = 'open' RETURNING user_id, price * remaining AS amount",
                    row -> new Holding(row.getInt(1), row.getLong(2)), id));
            int winningColumn = outcome == Outcome.YES ? 2 : 3;
            holdings.addAll(db.list(
                    "DELETE FROM positions WHERE market_id = ? RETURNING user_id, yes_qty, no_qty",
                    row -> new Holding(row.getInt(1), 100 * row.getLong(winningColumn)), id));

            var owed = new TreeMap<Integer, Long>();
            for (var holding : holdings) {
                if (holding.amount() > 0) owed.merge(holding.userId(), holding.amount(), Long::sum);
            }
            var userIds = owed.keySet().stream().mapToInt(Integer::intValue).toArray();
            var amounts = owed.values().stream().mapToLong(Long::longValue).toArray();
            db.execute("SELECT id FROM users WHERE id = ANY(?::int[]) ORDER BY id FOR NO KEY UPDATE", userIds);
            db.execute("UPDATE users u SET balance = u.balance + o.amount FROM unnest(?::int[], ?::bigint[]) AS o(id, amount) WHERE u.id = o.id", userIds, amounts);
            var market = db.find(
                    "UPDATE markets SET status = 'resolved', outcome = ? WHERE id = ? RETURNING " + Market.COLUMNS, Market::of, outcome.toString(), id).orElseThrow();
            return new ResolvedMarket(market, owed.size(), owed.values().stream().mapToLong(Long::longValue).sum());
        }));
    }

    private static long credit(Database.Session db, int userId, int amount) throws SQLException {
        return db.find("UPDATE users SET balance = balance + ? WHERE id = ? RETURNING balance", row -> row.getLong(1), amount, userId).orElseThrow();
    }
}
