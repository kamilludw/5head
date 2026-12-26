import java.util.HashMap;
import java.util.HashSet;
import java.util.Map;
import java.util.Set;

final class Totals {
    Rejects rejects = new Rejects(0, 0, 0);
    final Map<String, Place> places = new HashMap<>();
    final Map<String, Campaign> campaigns = new HashMap<>();

    static final class Place {
        int plays;
        int qualified;
        int impressions;
        int revenueCents;

        private void add(EnrichedPlay play) {
            plays++;
            if (play.isQualified()) qualified++;
            impressions += play.impressions();
            revenueCents += play.revenueCents();
        }
    }

    static final class Campaign {
        final String advertiser;
        int plays;
        int revenueCents;
        final Set<String> screens = new HashSet<>();
        EnrichedPlay last;

        private Campaign(EnrichedPlay first) {
            advertiser = first.advertiser();
            last = first;
        }

        private void add(EnrichedPlay play) {
            plays++;
            revenueCents += play.revenueCents();
            screens.add(play.screen());
            if (play.time() > last.time() || play.time() == last.time() && play.id() > last.id()) last = play;
        }
    }

    void add(Batch<EnrichedPlay> batch) {
        rejects = rejects.plus(batch.rejects());
        for (var play : batch.plays()) {
            places.computeIfAbsent(play.country() + "/" + play.venue() + "/" + play.daypart(), _ -> new Place()).add(play);
            campaigns.computeIfAbsent(play.campaign(), _ -> new Campaign(play)).add(play);
        }
    }
}
