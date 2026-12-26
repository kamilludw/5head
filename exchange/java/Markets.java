import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.sql.SQLException;
import java.util.ArrayList;
import java.util.List;
import org.eclipse.jetty.http.HttpHeader;
import org.eclipse.jetty.io.Content;
import org.eclipse.jetty.server.Response;

/** Everything about a market that anybody may read. */
final class Markets {
    private static final int EXPORT_BATCH = 1000;

    record Page(List<Market> markets, Integer next) {}

    record Level(int price, int qty) {}

    record Book(List<Level> yes, List<Level> no) {}

    record MarketWithBook(
            int id, String slug, String question, String category, String status, String outcome, Integer lastPrice, long volume, Book book) {}

    record SimulationRequest(int paths, int steps, long seed) {}

    record ExportedTrade(int id, int yesPrice, int qty, int makerId, int takerId, int t) {}

    private final Database database;

    Markets(Database database) {
        this.database = database;
    }

    void register(Router router) {
        router.on("GET", "/markets", this::list);
        router.on("GET", "/markets/{id}", this::get);
        router.on("GET", "/markets/{id}/analytics", this::analytics);
        router.on("POST", "/markets/{id}/simulate", this::simulate);
        router.on("GET", "/markets/{id}/trades.csv", this::exportTrades);
    }

    private Reply list(Call call) throws SQLException, ApiException {
        var status = call.query().getValue("status");
        if (status != null && !status.equals("open") && !status.equals("resolved")) throw new ApiException(ApiException.Reason.BAD_REQUEST);
        int after = call.queryInt("after", 0, 0, 999_999_999);
        int limit = call.queryInt("limit", 20, 1, 100);
        var markets = database.run(db -> db.list(
                "SELECT " + Market.COLUMNS + " FROM markets WHERE id > ? AND (?::text IS NULL OR status = $2) AND (?::text IS NULL OR category = $3) ORDER BY id LIMIT ?",
                Market::of, after, status, call.query().getValue("category"), limit));
        return Reply.json(200, new Page(markets, markets.size() == limit ? markets.getLast().id() : null));
    }

    private Reply get(Call call) throws SQLException, ApiException {
        int id = call.id();
        return database.run(db -> {
            var m = Market.find(db, id);
            var book = new Book(new ArrayList<>(), new ArrayList<>());
            db.list(
                    "SELECT outcome, price, sum(remaining)::int AS qty FROM orders WHERE market_id = ? AND status = 'open' GROUP BY outcome, price ORDER BY price DESC",
                    row -> {
                        var side = row.getString(1).equals("yes") ? book.yes() : book.no();
                        return side.size() < 10 && side.add(new Level(row.getInt(2), row.getInt(3)));
                    },
                    id);
            return Reply.json(200, new MarketWithBook(
                    m.id(), m.slug(), m.question(), m.category(), m.status(), m.outcome(), m.lastPrice(), m.volume(), book));
        });
    }

    private Reply analytics(Call call) throws SQLException, ApiException {
        int id = call.id();
        int bucket = call.queryInt("bucket", 3600, 1, 86_400);
        var trades = database.run(db -> {
            Market.find(db, id);
            return db.list(
                    "SELECT yes_price, qty, maker_id, taker_id, taker_outcome, extract(epoch FROM created_at)::int AS t FROM trades WHERE market_id = ? ORDER BY id DESC LIMIT 2000",
                    row -> new Analytics.Trade(row.getInt(1), row.getInt(2), row.getInt(3), row.getInt(4), row.getString(5), row.getInt(6)),
                    id);
        });
        return Reply.json(200, Analytics.of(trades.reversed(), bucket));
    }

    private Reply simulate(Call call) throws SQLException, ApiException, IOException {
        int id = call.id();
        var body = call.body(SimulationRequest.class);
        Call.requireRange(body.paths(), 1, 100_000);
        Call.requireRange(body.steps(), 1, 1000);
        Call.requireRange(body.seed(), 0, 4_294_967_295L);
        var market = database.run(db -> Market.find(db, id));
        int start = market.lastPrice() == null ? 50 : market.lastPrice();
        return Reply.json(200, Simulation.run(start, body.paths(), body.steps(), (int) body.seed()));
    }

    private Reply exportTrades(Call call) throws SQLException, ApiException {
        int id = call.id();
        database.run(db -> Market.find(db, id));
        return (response, callback) -> {
            response.getHeaders().put(HttpHeader.CONTENT_TYPE, "text/csv");
            write(response, "id,yes_price,qty,maker_id,taker_id,ts\n");
            List<ExportedTrade> batch;
            int last = 0;
            do {
                int after = last;
                batch = database.run(db -> db.list(
                        "SELECT id, yes_price, qty, maker_id, taker_id, extract(epoch FROM created_at)::int AS t FROM trades WHERE market_id = ? AND id > ? ORDER BY id LIMIT 1000",
                        row -> new ExportedTrade(row.getInt(1), row.getInt(2), row.getInt(3), row.getInt(4), row.getInt(5), row.getInt(6)),
                        id, after));
                var lines = new StringBuilder();
                for (var trade : batch) {
                    lines.append(trade.id()).append(',').append(trade.yesPrice()).append(',').append(trade.qty()).append(',')
                            .append(trade.makerId()).append(',').append(trade.takerId()).append(',').append(trade.t()).append('\n');
                    last = trade.id();
                }
                write(response, lines.toString());
            } while (batch.size() == EXPORT_BATCH);
            callback.succeeded();
        };
    }

    private static void write(Response response, String text) throws IOException {
        Content.Sink.write(response, false, StandardCharsets.UTF_8.encode(text));
    }
}
