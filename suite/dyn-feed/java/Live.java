import java.util.List;
import java.util.Map;
import lib.Screen;

/** What a rule may look at. Absent data is null, and so is stale data. */
record Live(int now, int hour, String venue, Feeds.Weather weather, Feeds.Match match, Integer available, Feeds.Price price) {

    static Live lookUp(Screen screen, Campaign campaign, Feeds feeds, Freshness fresh) {
        int now = fresh.now;
        var maxAge = campaign.maxAge();
        var weather = feeds.weather().byKey.get(screen.city());
        if (weather != null && !fresh.accept("weather", weather.at() + maxAge.weather())) weather = null;
        var match = currentMatch(feeds.fixtures().byKey.getOrDefault(screen.country(), List.of()), now);
        if (match != null && !fresh.accept("fixtures", match.at() + maxAge.fixtures())) match = null;
        var stock = feeds.stock().byKey.get(screen.city());
        if (stock != null && !fresh.accept("stock", stock.at() + maxAge.stock())) stock = null;
        var price = feeds.prices().byKey.getOrDefault(screen.country(), Map.of()).get(campaign.sku());
        if (price != null && !fresh.accept("prices", price.validUntil())) price = null;
        return new Live(
                now, (now / 3600 + utcOffset(screen.country())) % 24, screen.venue(),
                weather, match, stock == null ? null : stock.available().get(campaign.sku()), price);
    }

    private static Feeds.Match currentMatch(List<Feeds.Match> matches, int now) {
        for (var match : matches) {
            if (match.isLive()) return match;
        }
        for (var match : matches) {
            if (match.kickoff() > now) return match;
        }
        return null;
    }

    private static int utcOffset(String country) {
        return switch (country) {
            case "GB", "IE" -> 0;
            case "EE", "FI" -> 2;
            default -> 1;
        };
    }
}
