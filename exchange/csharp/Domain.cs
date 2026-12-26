namespace FiveHead.Exchange;

internal readonly record struct Maker(int OrderId, int UserId, int Price, int Remaining);

internal readonly record struct Fill(Maker Maker, int Qty, int TakerPrice);

internal sealed record Match(List<Fill> Fills, int Remaining, int Spent);

internal readonly record struct Trade(int YesPrice, int Qty, int MakerId, int TakerId, string TakerOutcome, int T);

internal readonly record struct Candle(int T, int O, int H, int L, int C, long V);

internal sealed record Trader(int UserId)
{
    public long Volume { get; private set; }
    public long Pnl { get; private set; }

    public void Add(int qty, int pnl)
    {
        Volume += qty;
        Pnl += pnl;
    }
}

internal sealed record Analytics(int Trades, int? LastPrice, long VwapMilli, List<Candle> Candles, List<Trader> TopTraders);

internal sealed record Simulation(int Paths, int Steps, int Yes, int No, int Undecided, long MeanMilli, int[] Percentiles);

internal readonly record struct Holding(int UserId, long Amount);

/// <summary>Pure rules of the market. No I/O; see spec/SPEC.md.</summary>
internal static class Domain
{
    public static string Opposite(string outcome) => outcome == "yes" ? "no" : "yes";

    /// <param name="makers">The crossing orders, best first.</param>
    public static Match MatchOrder(int price, int qty, IEnumerable<Maker> makers)
    {
        var fills = new List<Fill>();
        var remaining = qty;
        var spent = 0;
        foreach (var maker in makers)
        {
            if (remaining == 0) break;
            var filled = Math.Min(remaining, maker.Remaining);
            var takerPrice = 100 - maker.Price;
            fills.Add(new Fill(maker, filled, takerPrice));
            remaining -= filled;
            spent += filled * takerPrice;
        }
        return new Match(fills, remaining, spent + remaining * price);
    }

    /// <param name="trades">Oldest first.</param>
    public static Analytics Analyse(List<Trade> trades, int bucket)
    {
        if (trades.Count == 0) return new Analytics(0, null, 0, [], []);
        var last = trades[^1].YesPrice;
        var candles = new List<Candle>();
        var traders = new Dictionary<int, Trader>();
        var notional = 0L;
        var volume = 0L;
        foreach (var trade in trades)
        {
            var p = trade.YesPrice;
            var t = trade.T - trade.T % bucket;
            if (candles.Count == 0 || candles[^1].T != t) candles.Add(new Candle(t, p, p, p, p, 0));
            var candle = candles[^1];
            candles[^1] = candle with { H = Math.Max(candle.H, p), L = Math.Min(candle.L, p), C = p, V = candle.V + trade.Qty };
            notional += p * trade.Qty;
            volume += trade.Qty;

            var takerPnl = (trade.TakerOutcome == "yes" ? last - p : p - last) * trade.Qty;
            TraderOf(trade.TakerId).Add(trade.Qty, takerPnl);
            TraderOf(trade.MakerId).Add(trade.Qty, -takerPnl);
        }
        var topTraders = traders.Values.OrderByDescending(trader => trader.Volume).ThenBy(trader => trader.UserId).Take(10).ToList();
        return new Analytics(trades.Count, last, 1000 * notional / volume, candles, topTraders);

        Trader TraderOf(int userId)
        {
            if (!traders.TryGetValue(userId, out var trader)) traders[userId] = trader = new Trader(userId);
            return trader;
        }
    }

    public static Simulation Simulate(int start, int paths, int steps, uint seed)
    {
        var histogram = new int[101];
        var s = seed ^ 0x9E3779B9;
        if (s == 0) s = 1;
        var yes = 0;
        var no = 0;
        for (var path = 0; path < paths; path++)
        {
            double p = start;
            var bucket = -1;
            for (var step = 0; step < steps; step++)
            {
                s ^= s << 13;
                s ^= s >> 17;
                s ^= s << 5;
                p = p + (s / 4294967296.0 - 0.5) * 8;
                if (p <= 0)
                {
                    no++;
                    bucket = 0;
                    break;
                }
                if (p >= 100)
                {
                    yes++;
                    bucket = 100;
                    break;
                }
            }
            if (bucket == -1) bucket = (int)Math.Floor(p);
            histogram[bucket]++;
        }

        var sum = histogram.Select((count, bucket) => (long)count * bucket).Sum();
        int[] percentiles = [.. new[] { 5, 25, 50, 75, 95 }.Select(q => Percentile(histogram, (paths * q + 99) / 100))];
        return new Simulation(paths, steps, yes, no, paths - yes - no, 1000 * sum / paths, percentiles);
    }

    /// <summary>Sums what each user is owed, by user id ascending, leaving out users owed nothing.</summary>
    public static List<Holding> Payouts(IEnumerable<Holding> holdings) =>
        holdings.GroupBy(holding => holding.UserId, holding => holding.Amount)
            .Select(amounts => new Holding(amounts.Key, amounts.Sum()))
            .Where(owed => owed.Amount > 0)
            .OrderBy(owed => owed.UserId)
            .ToList();

    private static int Percentile(int[] histogram, int rank)
    {
        var seen = 0;
        for (var bucket = 0; bucket < histogram.Length; bucket++)
        {
            seen += histogram[bucket];
            if (seen >= rank) return bucket;
        }
        return 100;
    }
}
