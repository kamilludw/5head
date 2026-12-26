using Microsoft.AspNetCore.Http.HttpResults;
using Npgsql;

namespace FiveHead.Exchange;

/// <summary>What users do with their money, and how the admin settles a market.</summary>
internal static class TradingEndpoints
{
    private const int NewUserBalance = 1_000_000;
    private const string? NoLocation = null;

    public static void MapTrading(this WebApplication app)
    {
        app.MapPost("/users", CreateUser);
        app.MapPost("/markets/{id}/orders", PlaceOrder);
        app.MapDelete("/orders/{id}", CancelOrder);
        app.MapGet("/me/portfolio", GetPortfolio);
        app.MapPost("/markets/{id}/resolve", Resolve);
    }

    private static async Task<Created<User>> CreateUser(
        HttpRequest request, Tokens tokens, NpgsqlDataSource db, CancellationToken cancellationToken)
    {
        var body = await request.ReadAsync(ExchangeJson.Default.NewUser, cancellationToken);
        if (!Input.IsUserName(body.Name)) throw ApiException.BadRequest();
        var id = await db.Sql(
            "INSERT INTO users (name, balance) VALUES ($1, $2) ON CONFLICT (name) DO NOTHING RETURNING id",
            body.Name, NewUserBalance).SingleAsync(row => row.GetInt32(0), ApiException.NameTaken, cancellationToken);
        return TypedResults.Created(NoLocation, new User(id, body.Name, NewUserBalance, tokens.Sign(id)));
    }

    private static async Task<Created<PlacedOrder>> PlaceOrder(
        string id, HttpRequest request, Tokens tokens, NpgsqlDataSource db, CancellationToken cancellationToken)
    {
        var userId = tokens.Authenticate(request);
        var marketId = Input.PathId(id);
        var (outcome, price, qty) = await request.ReadAsync(ExchangeJson.Default.OrderRequest, cancellationToken);
        if (!Input.IsOutcome(outcome) || price is < 1 or > 99 || qty is < 1 or > 10_000) throw ApiException.BadRequest();

        await using var connection = await db.OpenConnectionAsync(cancellationToken);
        await using var transaction = await connection.BeginTransactionAsync(cancellationToken);
        await LockOpenMarketAsync(transaction, marketId, cancellationToken);
        var available = await transaction.Sql("SELECT balance FROM users WHERE id = $1 FOR NO KEY UPDATE", userId)
            .SingleAsync(row => row.GetInt64(0), ApiException.Unauthorized, cancellationToken);
        if (price * qty > available) throw ApiException.InsufficientFunds();

        // Every maker has at least 1 remaining, so `qty` makers always suffice.
        var makers = await transaction.Sql(
            "SELECT id, user_id, price, remaining FROM orders WHERE market_id = $1 AND outcome = $2 AND status = 'open' AND price >= $3 AND user_id <> $4 ORDER BY price DESC, id LIMIT $5",
            marketId, Domain.Opposite(outcome), 100 - price, userId, qty)
            .ListAsync(row => new Maker(row.GetInt32(0), row.GetInt32(1), row.GetInt32(2), row.GetInt32(3)), cancellationToken);
        var match = Domain.MatchOrder(price, qty, makers);
        var status = match.Remaining == 0 ? "filled" : "open";
        var orderId = await transaction.Sql(
            "INSERT INTO orders (market_id, user_id, outcome, price, qty, remaining, status) VALUES ($1, $2, $3, $4, $5, $6, $7) RETURNING id",
            marketId, userId, outcome, price, qty, match.Remaining, status)
            .SingleAsync(row => row.GetInt32(0), cancellationToken);
        var order = new Order(orderId, marketId, outcome, price, qty, match.Remaining, status);
        var tradeIds = match.Fills.Count > 0 ? await RecordFillsAsync(transaction, userId, order, match.Fills, cancellationToken) : [];
        var balance = await CreditAsync(transaction, userId, -match.Spent, cancellationToken);
        await transaction.CommitAsync(cancellationToken);
        return TypedResults.Created(NoLocation, new PlacedOrder(order, match.Fills.Zip(tradeIds, (fill, tradeId) => new TradeFill(tradeId, fill.TakerPrice, fill.Qty)), balance));
    }

    /// <summary>Settles the fills between the taker and the makers, and returns the ids of the trades.</summary>
    private static async Task<List<int>> RecordFillsAsync(
        NpgsqlTransaction transaction, int takerId, Order order, List<Fill> fills, CancellationToken cancellationToken)
    {
        int[] makerOrderIds = [.. fills.Select(fill => fill.Maker.OrderId)];
        int[] makerIds = [.. fills.Select(fill => fill.Maker.UserId)];
        int[] quantities = [.. fills.Select(fill => fill.Qty)];
        int[] yesPrices = [.. fills.Select(fill => order.Outcome == "yes" ? fill.TakerPrice : fill.Maker.Price)];
        var filled = order.Qty - order.Remaining;

        await transaction.Sql(
            "UPDATE orders o SET remaining = o.remaining - f.qty, status = CASE WHEN o.remaining = f.qty THEN 'filled' ELSE 'open' END FROM unnest($1::int[], $2::int[]) AS f(id, qty) WHERE o.id = f.id",
            makerOrderIds, quantities).ExecuteAsync(cancellationToken);
        var tradeIds = await transaction.Sql(
            "INSERT INTO trades (market_id, maker_order_id, taker_order_id, maker_id, taker_id, taker_outcome, yes_price, qty) SELECT $1, f.maker_order_id, $2, f.maker_id, $3, $4, f.yes_price, f.qty FROM unnest($5::int[], $6::int[], $7::int[], $8::int[]) WITH ORDINALITY AS f(maker_order_id, maker_id, yes_price, qty, n) ORDER BY f.n RETURNING id",
            order.MarketId, order.Id, takerId, order.Outcome, makerOrderIds, makerIds, yesPrices, quantities)
            .ListAsync(row => row.GetInt32(0), cancellationToken);
        int[] userIds = [.. makerIds, takerId];
        string[] outcomes = [.. Enumerable.Repeat(Domain.Opposite(order.Outcome), fills.Count), order.Outcome];
        int[] gains = [.. quantities, filled];
        await transaction.Sql(
            "INSERT INTO positions (user_id, market_id, yes_qty, no_qty) SELECT f.user_id, $1, sum(CASE WHEN f.outcome = 'yes' THEN f.qty ELSE 0 END), sum(CASE WHEN f.outcome = 'no' THEN f.qty ELSE 0 END) FROM unnest($2::int[], $3::text[], $4::int[]) AS f(user_id, outcome, qty) GROUP BY f.user_id ON CONFLICT (user_id, market_id) DO UPDATE SET yes_qty = positions.yes_qty + excluded.yes_qty, no_qty = positions.no_qty + excluded.no_qty",
            order.MarketId, userIds, outcomes, gains).ExecuteAsync(cancellationToken);
        await transaction.Sql(
            "UPDATE markets SET last_price = $2, volume = volume + $3 WHERE id = $1",
            order.MarketId, yesPrices[^1], filled).ExecuteAsync(cancellationToken);
        return tradeIds;
    }

    private static async Task<CancelledOrder> CancelOrder(
        string id, HttpRequest request, Tokens tokens, NpgsqlDataSource db, CancellationToken cancellationToken)
    {
        var userId = tokens.Authenticate(request);
        var orderId = Input.PathId(id);

        await using var connection = await db.OpenConnectionAsync(cancellationToken);
        await using var transaction = await connection.BeginTransactionAsync(cancellationToken);
        var (marketId, ownerId) = await transaction.Sql("SELECT market_id, user_id FROM orders WHERE id = $1", orderId)
            .SingleAsync(row => (row.GetInt32(0), row.GetInt32(1)), ApiException.NotFound, cancellationToken);
        if (ownerId != userId) throw ApiException.Forbidden();
        await transaction.Sql("SELECT status FROM markets WHERE id = $1 FOR NO KEY UPDATE", marketId).ExecuteAsync(cancellationToken);
        var order = await transaction.Sql(
            "UPDATE orders SET status = 'cancelled' WHERE id = $1 AND status = 'open' RETURNING id, market_id, outcome, price, qty, remaining, status",
            orderId).SingleAsync(ReadOrder, ApiException.OrderNotOpen, cancellationToken);
        var balance = await CreditAsync(transaction, userId, order.Price * order.Remaining, cancellationToken);
        await transaction.CommitAsync(cancellationToken);
        return new CancelledOrder(order, balance);
    }

    private static async Task<Portfolio> GetPortfolio(
        HttpRequest request, Tokens tokens, NpgsqlDataSource db, CancellationToken cancellationToken)
    {
        var userId = tokens.Authenticate(request);
        var balance = await db.Sql("SELECT balance FROM users WHERE id = $1", userId)
            .SingleAsync(row => row.GetInt64(0), ApiException.Unauthorized, cancellationToken);
        var positions = await db.Sql(
            "SELECT p.market_id, m.slug, p.yes_qty, p.no_qty, m.last_price FROM positions p JOIN markets m ON m.id = p.market_id WHERE p.user_id = $1 ORDER BY p.market_id",
            userId).ListAsync(ReadPosition, cancellationToken);
        var openOrders = await db.Sql(
            "SELECT id, market_id, outcome, price, remaining FROM orders WHERE user_id = $1 AND status = 'open' ORDER BY id DESC",
            userId).ListAsync(
                row => new OpenOrder(row.GetInt32(0), row.GetInt32(1), row.GetString(2), row.GetInt32(3), row.GetInt32(4)),
                cancellationToken);
        var equity = balance + positions.Sum(position => position.Value) + openOrders.Sum(order => (long)order.Price * order.Remaining);
        return new Portfolio(balance, equity, positions, openOrders);
    }

    private static async Task<Resolution> Resolve(
        string id, HttpRequest request, Tokens tokens, NpgsqlDataSource db, CancellationToken cancellationToken)
    {
        if (tokens.Authenticate(request) != Tokens.AdminId) throw ApiException.Forbidden();
        var marketId = Input.PathId(id);
        var outcome = (await request.ReadAsync(ExchangeJson.Default.ResolutionRequest, cancellationToken)).Outcome;
        if (!Input.IsOutcome(outcome)) throw ApiException.BadRequest();

        await using var connection = await db.OpenConnectionAsync(cancellationToken);
        await using var transaction = await connection.BeginTransactionAsync(cancellationToken);
        await LockOpenMarketAsync(transaction, marketId, cancellationToken);
        var refunds = await transaction.Sql(
            "UPDATE orders SET status = 'cancelled' WHERE market_id = $1 AND status = 'open' RETURNING user_id, price * remaining AS amount",
            marketId).ListAsync(row => new Holding(row.GetInt32(0), row.GetInt32(1)), cancellationToken);
        var winnings = await transaction.Sql("DELETE FROM positions WHERE market_id = $1 RETURNING user_id, yes_qty, no_qty", marketId)
            .ListAsync(row => new Holding(row.GetInt32(0), 100 * row.GetInt64(outcome == "yes" ? 1 : 2)), cancellationToken);
        var owed = Domain.Payouts(refunds.Concat(winnings));
        int[] userIds = [.. owed.Select(payout => payout.UserId)];
        long[] amounts = [.. owed.Select(payout => payout.Amount)];
        await transaction.Sql("SELECT id FROM users WHERE id = ANY($1::int[]) ORDER BY id FOR NO KEY UPDATE", userIds).ExecuteAsync(cancellationToken);
        await transaction.Sql(
            "UPDATE users u SET balance = u.balance + o.amount FROM unnest($1::int[], $2::bigint[]) AS o(id, amount) WHERE u.id = o.id",
            userIds, amounts).ExecuteAsync(cancellationToken);
        var market = await transaction.Sql(
            $"UPDATE markets SET status = 'resolved', outcome = $2 WHERE id = $1 RETURNING {Market.Columns}",
            marketId, outcome).SingleAsync(Market.Read, cancellationToken);
        await transaction.CommitAsync(cancellationToken);
        return new Resolution(market, owed.Count, amounts.Sum());
    }

    private static async Task LockOpenMarketAsync(NpgsqlTransaction transaction, int id, CancellationToken cancellationToken)
    {
        var status = await transaction.Sql("SELECT status FROM markets WHERE id = $1 FOR NO KEY UPDATE", id)
            .SingleAsync(row => row.GetString(0), ApiException.NotFound, cancellationToken);
        if (status != "open") throw ApiException.MarketClosed();
    }

    private static Task<long> CreditAsync(NpgsqlTransaction transaction, int userId, int amount, CancellationToken cancellationToken) =>
        transaction.Sql("UPDATE users SET balance = balance + $2 WHERE id = $1 RETURNING balance", userId, amount)
            .SingleAsync(row => row.GetInt64(0), cancellationToken);

    private static Order ReadOrder(NpgsqlDataReader row) => new(
        row.GetInt32(0), row.GetInt32(1), row.GetString(2), row.GetInt32(3), row.GetInt32(4), row.GetInt32(5), row.GetString(6));

    private static Position ReadPosition(NpgsqlDataReader row)
    {
        var (yes, no) = (row.GetInt64(2), row.GetInt64(3));
        var last = row.IsDBNull(4) ? 50 : row.GetInt32(4);
        return new Position(row.GetInt32(0), row.GetString(1), yes, no, yes * last + no * (100 - last));
    }
}
