import com.fasterxml.jackson.annotation.JsonInclude;
import java.util.List;
import java.util.OptionalInt;
import lib.Screen;

record Decision(String screen, String campaign, String variant, int rank, Show show, List<String> stale, int until) {
    /** Absent data is null or empty, and left out. */
    @JsonInclude(JsonInclude.Include.NON_ABSENT)
    record Show(String city, Feeds.Sky sky, Integer tempDeci, String match, Integer available, Integer cents, OptionalInt wasCents) {
        static Show of(String city, Live live) {
            var weather = live.weather();
            var price = live.price();
            return new Show(
                    city, weather == null ? null : weather.sky(), weather == null ? null : weather.tempDeci(),
                    live.match() == null ? null : describe(live.match()), live.available(),
                    price == null ? null : price.cents(), price == null ? OptionalInt.empty() : price.wasCents());
        }
    }

    static Decision of(Screen screen, Campaign campaign, Feeds feeds, int now) {
        var fresh = new Freshness(now);
        var live = Live.lookUp(screen, campaign, feeds, fresh);
        int rank = 0;
        while (!campaign.variants().get(rank).fits(live)) rank++;
        return new Decision(
                screen.code(), campaign.id(), campaign.variants().get(rank).id(), rank, Show.of(screen.city(), live), fresh.stale, fresh.until);
    }

    private static String describe(Feeds.Match match) {
        return match.score()
                .map(score -> match.home() + " " + score.home() + "–" + score.away() + " " + match.away())
                .orElseGet(() -> match.home() + " v " + match.away());
    }
}
