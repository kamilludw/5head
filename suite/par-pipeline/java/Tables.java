import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import lib.Rng;
import lib.Screen;

/** What plays are looked up in. */
final class Tables {
    private static final List<String> ADVERTISERS = List.of(
            "Burger Barn", "City Theatre", "Fjord Water", "Lumen Energy", "Nordic Air",
            "Oak Bank", "Pixel Phones", "Swift Parcels", "Tiger Cola", "Vela Optics");
    private static final List<String> DAYPARTS = List.of("night", "morning", "day", "evening");

    private final Map<String, Site> sites = new HashMap<>();
    private final Map<String, Campaign> campaigns = new HashMap<>();

    private record Site(Screen screen, int[] hourly) {}

    private record Campaign(String advertiser, int cpmCents, int minShownMs) {}

    Tables(List<Screen> screens) {
        for (var screen : screens) sites.put(screen.code(), new Site(screen, screen.hourlyImpressions()));
        var rng = new Rng(2);
        for (int n = 0; n < Log.CAMPAIGNS; n++) {
            campaigns.put(Log.campaignName(n), new Campaign(ADVERTISERS.get(rng.below(10)), 200 + rng.below(1800), 2000 + rng.below(6000)));
        }
    }

    Batch<EnrichedPlay> enrich(Batch<Play> batch) {
        var plays = new ArrayList<EnrichedPlay>();
        int forged = 0;
        int unknown = 0;
        for (var play : batch.plays()) {
            if (!Log.formatSignature(Log.sign(play.screen(), play.campaign(), play.time(), play.shownMs())).equals(play.signature())) {
                forged++;
                continue;
            }
            var site = sites.get(play.screen());
            var campaign = campaigns.get(play.campaign());
            if (site == null || campaign == null) {
                unknown++;
                continue;
            }
            // 1970 began on a Thursday; the week of the table begins on Monday.
            int hour = (play.time() / 3600 + 72) % 168;
            int impressions = site.hourly[hour] * play.shownMs() / 60_000;
            boolean isQualified = play.isOk() && play.shownMs() >= campaign.minShownMs;
            plays.add(new EnrichedPlay(
                    play.id(), play.time(), play.screen(), play.campaign(), campaign.advertiser, site.screen.country(), site.screen.venue(),
                    DAYPARTS.get(hour % 24 / 6), isQualified, impressions, isQualified ? impressions * campaign.cpmCents / 1000 : 0));
        }
        return new Batch<>(plays, new Rejects(batch.rejects().unreadable(), forged, unknown));
    }
}
