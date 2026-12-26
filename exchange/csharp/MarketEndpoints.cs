using System.Globalization;
using System.Text;
using Npgsql;

namespace FiveHead.Exchange;

/// <summary>What anyone may read about the markets.</summary>
internal static class MarketEndpoints
{
    public static void MapMarkets(this WebApplication app)
    {
        app.MapGet("/markets", List);
        app.MapGet("/markets/{id}", Get);
        app.MapGet("/markets/{id}/analytics", Analyse);
        app.MapPost("/markets/{id}/simulate", Simulate);
        app.MapGet("/markets/{id}/trades.csv", ExportTrades);
    }

    private static async Task<MarketPage> List(
        string? status, string? category, string? after, string? limit, NpgsqlDataSource db, CancellationToken cancellationToken)
    {
        if (status is not (null or "open" or "resolved")) throw ApiException.BadRequest();
        var afterId = Input.QueryNumber(after, 0, 0, 999_999_999);
        var pageSize = Input.QueryNumber(limit, 20, 1, 100);
        var markets = await db.Sql(
            $"SELECT {Market.Columns} FROM markets WHERE id > $1 AND ($2::text IS NULL OR status = $2) AND ($3::text IS NULL OR category = $3) ORDER BY id LIMIT $4",
            afterId, status, category, pageSize).ListAsync(Market.Read, cancellationToken);
        return new MarketPage(markets, markets.Count == pageSize ? markets[^1].Id : null);
    }

    private static async Task<MarketWithBook> Get(string id, NpgsqlDataSource db, CancellationToken cancellationToken)
    {
        var market = await FindAsync(db, Input.PathId(id), cancellationToken);
        var levels = await db.Sql(
            "SELECT outcome, price, sum(remaining)::int AS qty FROM orders WHERE market_id = $1 AND status = 'open' GROUP BY outcome, price ORDER BY price DESC",
            market.Id).ListAsync(row => (Outcome: row.GetString(0), Level: new Level(row.GetInt32(1), row.GetInt32(2))), cancellationToken);
        return new MarketWithBook(market, new Book(Best("yes"), Best("no")));

        IEnumerable<Level> Best(string outcome) => levels.Where(entry => entry.Outcome == outcome).Select(entry => entry.Level).Take(10);
    }

    private static async Task<Analytics> Analyse(string id, string? bucket, NpgsqlDataSource db, CancellationToken cancellationToken)
    {
        var marketId = Input.PathId(id);
        var seconds = Input.QueryNumber(bucket, 3600, 1, 86_400);
        await FindAsync(db, marketId, cancellationToken);
        var trades = await db.Sql(
            "SELECT yes_price, qty, maker_id, taker_id, taker_outcome, extract(epoch FROM created_at)::int AS t FROM trades WHERE market_id = $1 ORDER BY id DESC LIMIT 2000",
            marketId).ListAsync(
                row => new Trade(row.GetInt32(0), row.GetInt32(1), row.GetInt32(2), row.GetInt32(3), row.GetString(4), row.GetInt32(5)),
                cancellationToken);
        trades.Reverse();
        return Domain.Analyse(trades, seconds);
    }

    private static async Task<Simulation> Simulate(string id, HttpRequest request, NpgsqlDataSource db, CancellationToken cancellationToken)
    {
        var marketId = Input.PathId(id);
        var (paths, steps, seed) = await request.ReadAsync(ExchangeJson.Default.SimulationRequest, cancellationToken);
        if (paths is < 1 or > 100_000 || steps is < 1 or > 1000) throw ApiException.BadRequest();
        var market = await FindAsync(db, marketId, cancellationToken);
        return Domain.Simulate(market.LastPrice ?? 50, paths, steps, seed);
    }

    private static async Task ExportTrades(string id, HttpResponse response, NpgsqlDataSource db, CancellationToken cancellationToken)
    {
        var marketId = Input.PathId(id);
        await FindAsync(db, marketId, cancellationToken);
        response.ContentType = "text/csv";
        var chunk = new StringBuilder("id,yes_price,qty,maker_id,taker_id,ts\n");
        var after = 0;
        int count;
        do
        {
            count = await db.Sql(
                "SELECT id, yes_price, qty, maker_id, taker_id, extract(epoch FROM created_at)::int AS t FROM trades WHERE market_id = $1 AND id > $2 ORDER BY id LIMIT 1000",
                marketId, after).ForEachAsync(
                    row =>
                    {
                        after = row.GetInt32(0);
                        chunk.Append(CultureInfo.InvariantCulture, $"{after},{row.GetInt32(1)},{row.GetInt32(2)},{row.GetInt32(3)},{row.GetInt32(4)},{row.GetInt32(5)}\n");
                    },
                    cancellationToken);
            await response.WriteAsync(chunk.ToString(), cancellationToken);
            chunk.Clear();
        }
        while (count == 1000);
    }

    private static Task<Market> FindAsync(NpgsqlDataSource db, int id, CancellationToken cancellationToken) =>
        db.Sql($"SELECT {Market.Columns} FROM markets WHERE id = $1", id).SingleAsync(Market.Read, ApiException.NotFound, cancellationToken);
}
