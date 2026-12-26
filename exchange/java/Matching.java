import java.util.ArrayList;
import java.util.List;

/** What a new order bought, what is left of it, and what that costs together. */
record Matching(List<Fill> fills, int remaining, int spent) {
    record Maker(int orderId, int userId, int price, int remaining) {}

    record Fill(Maker maker, int qty, int takerPrice) {}

    /** Expects the crossing orders, best first. */
    static Matching of(int price, int qty, List<Maker> makers) {
        var fills = new ArrayList<Fill>();
        int remaining = qty;
        int spent = 0;
        for (var maker : makers) {
            if (remaining == 0) break;
            int filled = Math.min(remaining, maker.remaining());
            int takerPrice = 100 - maker.price();
            fills.add(new Fill(maker, filled, takerPrice));
            remaining -= filled;
            spent += filled * takerPrice;
        }
        return new Matching(fills, remaining, spent + remaining * price);
    }
}
