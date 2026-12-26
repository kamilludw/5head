import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.List;

record Analytics(int trades, Integer lastPrice, long vwapMilli, List<Candle> candles, List<Trader> topTraders) {
    private static final Comparator<Trader> BY_VOLUME = Comparator.comparingLong(Trader::volume).reversed().thenComparingInt(Trader::userId);

    record Trade(int yesPrice, int qty, int makerId, int takerId, String takerOutcome, int t) {}

    record Candle(int t, int o, int h, int l, int c, long v) {
        Candle plus(Trade trade) {
            int price = trade.yesPrice();
            return new Candle(t, o, Math.max(h, price), Math.min(l, price), price, v + trade.qty());
        }
    }

    record Trader(int userId, long volume, long pnl) {
        Trader plus(Trader other) {
            return new Trader(userId, volume + other.volume, pnl + other.pnl);
        }
    }

    /** Expects the oldest trade first. */
    static Analytics of(List<Trade> trades, int bucket) {
        if (trades.isEmpty()) return new Analytics(0, null, 0, List.of(), List.of());
        int last = trades.getLast().yesPrice();

        var candles = new ArrayList<Candle>();
        var traders = new HashMap<Integer, Trader>();
        long notional = 0;
        long volume = 0;
        for (var trade : trades) {
            int price = trade.yesPrice();
            int qty = trade.qty();
            int t = trade.t() - trade.t() % bucket;
            if (candles.isEmpty() || candles.getLast().t() != t) candles.add(new Candle(t, price, price, price, price, qty));
            else candles.set(candles.size() - 1, candles.getLast().plus(trade));
            notional += price * qty;
            volume += qty;

            int yesPnl = (last - price) * qty;
            int takerPnl = trade.takerOutcome().equals("yes") ? yesPnl : -yesPnl;
            traders.merge(trade.takerId(), new Trader(trade.takerId(), qty, takerPnl), Trader::plus);
            traders.merge(trade.makerId(), new Trader(trade.makerId(), qty, -takerPnl), Trader::plus);
        }
        var topTraders = traders.values().stream().sorted(BY_VOLUME).limit(10).toList();
        return new Analytics(trades.size(), last, 1000 * notional / volume, candles, topTraders);
    }
}
