import java.util.List;

/** @param variants in order of preference; the last one has no conditions */
record Campaign(String id, String sku, MaxAge maxAge, List<Variant> variants) {
    static final List<Campaign> ALL = List.of(
            new Campaign("rainwear", "umbrella", new MaxAge(3600, 900, 7200), List.of(
                    new Variant("rain-deal", new Condition.SkyIs(List.of(Feeds.Sky.RAIN, Feeds.Sky.SNOW)), new Condition.InStock(5), new Condition.Discount(20)),
                    new Variant("rain-nearby", new Condition.SkyIs(List.of(Feeds.Sky.RAIN, Feeds.Sky.SNOW)), new Condition.InStock(1)),
                    new Variant("grey-commute", new Condition.SkyIs(List.of(Feeds.Sky.CLOUD, Feeds.Sky.FOG)), new Condition.VenueIs(List.of("bus_shelter", "metro", "rail", "street"))),
                    new Variant("dry-deal", new Condition.Discount(30)),
                    new Variant("cold-snap", new Condition.Temperature(-600, 50)),
                    new Variant("brand"))),
            new Campaign("cold-drinks", "lemonade", new MaxAge(5400, 600, 3600), List.of(
                    new Variant("heatwave", new Condition.Temperature(280, 600), new Condition.InStock(10)),
                    new Variant("sunny-match", new Condition.SkyIs(List.of(Feeds.Sky.SUN)), new Condition.MatchLive()),
                    new Variant("warm-deal", new Condition.Temperature(200, 600), new Condition.Discount(15)),
                    new Variant("evening", new Condition.Hours(17, 23), new Condition.VenueIs(List.of("cinema", "mall", "pub", "stadium"))),
                    new Variant("in-stock", new Condition.InStock(20)),
                    new Variant("brand"))),
            new Campaign("match-day", "scarf", new MaxAge(7200, 1800, 7200), List.of(
                    new Variant("live-score", new Condition.MatchLive(), new Condition.VenueIs(List.of("gym", "metro", "pub", "stadium", "street"))),
                    new Variant("kick-off-soon", new Condition.MatchSoon(), new Condition.InStock(1)),
                    new Variant("cold-stand", new Condition.Temperature(-600, 80), new Condition.InStock(1)),
                    new Variant("after-work", new Condition.Hours(16, 20), new Condition.Discount(10)),
                    new Variant("brand"))),
            new Campaign("coffee", "flat-white", new MaxAge(1800, 1200, 5400), List.of(
                    new Variant("frosty", new Condition.Temperature(-600, 30), new Condition.Hours(5, 20)),
                    new Variant("rainy-break", new Condition.SkyIs(List.of(Feeds.Sky.RAIN, Feeds.Sky.FOG)), new Condition.VenueIs(List.of("office", "retail", "university"))),
                    new Variant("half-time", new Condition.MatchLive(), new Condition.VenueIs(List.of("pub", "stadium"))),
                    new Variant("offer", new Condition.Discount(25), new Condition.InStock(1)),
                    new Variant("morning", new Condition.Hours(5, 11)),
                    new Variant("brand"))));

    /** In seconds. */
    record MaxAge(int weather, int fixtures, int stock) {}

    record Variant(String id, List<Condition> when) {
        Variant(String id, Condition... when) {
            this(id, List.of(when));
        }

        boolean fits(Live live) {
            for (var condition : when) {
                if (!condition.holds(live)) return false;
            }
            return true;
        }
    }
}
