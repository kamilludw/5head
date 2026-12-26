import java.util.List;

record Settlement(String id, Outcome.Bid winner, int bids, int noBids, int failures, int skipped) {
    /** The highest price wins, the first of equals, and pays the second price or the floor. */
    static Settlement of(String id, long floorCents, List<Outcome> outcomes, int skipped) {
        Outcome.Bid best = null;
        long second = floorCents;
        int bids = 0;
        int noBids = 0;
        int failures = 0;
        for (var outcome : outcomes) {
            switch (outcome) {
                case Outcome.NoBid _ -> noBids++;
                case Outcome.Failure _ -> failures++;
                case Outcome.Bid bid -> {
                    bids++;
                    if (best == null) {
                        best = bid;
                    } else if (bid.priceCents() > best.priceCents()) {
                        second = best.priceCents();
                        best = bid;
                    } else {
                        second = Math.max(second, bid.priceCents());
                    }
                }
            }
        }
        var winner = best == null ? null : new Outcome.Bid(best.dsp(), best.adId(), second);
        return new Settlement(id, winner, bids, noBids, failures, skipped);
    }
}
