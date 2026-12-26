import java.util.ArrayList;
import java.util.Collection;
import java.util.Comparator;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

final class Query {
    private static final Report.Period PERIOD = new Report.Period("2026-11-01", "2026-11-30");
    private static final int MIN_WEEKLY = 5000;
    private static final int MAX_GROUPS = 40;
    private static final int TOP_SCREENS = 3;

    private static final Comparator<Group> BEST_GROUP = Comparator.comparingLong((Group group) -> group.revenueCents).reversed()
            .thenComparing(group -> group.place.country()).thenComparing(group -> group.place.venue());
    private static final Comparator<Report.ScreenResult> BEST_SCREEN =
            Comparator.comparingLong(Report.ScreenResult::revenueCents).reversed().thenComparing(Report.ScreenResult::code);

    private Query() {}

    private record Place(String country, String venue) {}

    private static final class Group {
        final Place place;
        int bookings;
        long impressions;
        long revenueCents;
        final Set<String> campaigns = new HashSet<>();
        final Set<String> advertisers = new HashSet<>();
        final List<Report.ScreenResult> screens = new ArrayList<>();

        Group(Place place) {
            this.place = place;
        }

        void add(Export.Screen screen, List<Export.Booking> booked) {
            long screenCents = 0;
            for (var booking : booked) {
                long reached = (long) (screen.weeklyImpressions() * booking.share());
                impressions += reached;
                screenCents += reached * booking.cpmCents() / 1000;
                campaigns.add(booking.campaign());
                advertisers.add(booking.advertiser());
            }
            bookings += booked.size();
            revenueCents += screenCents;
            var size = screen.size().width() + "x" + screen.size().height();
            screens.add(new Report.ScreenResult(screen.code(), screen.name(), screen.place().city(), size, booked.size(), screenCents));
        }

        Report.Group report() {
            return new Report.Group(
                    place.country(), place.venue(), screens.size(), bookings, impressions, revenueCents, campaigns.size(),
                    advertisers.stream().sorted().toList(), screens.stream().sorted(BEST_SCREEN).limit(TOP_SCREENS).toList());
        }
    }

    static Report report(Export export) {
        var groups = group(export.screens()).stream().sorted(BEST_GROUP).toList();
        return new Report(
                export.network(), export.exportedAt(), PERIOD, groups.stream().mapToInt(group -> group.screens.size()).sum(),
                groups.stream().mapToInt(group -> group.bookings).sum(), groups.stream().mapToLong(group -> group.revenueCents).sum(),
                groups.stream().limit(MAX_GROUPS).map(Group::report).toList());
    }

    private static Collection<Group> group(List<Export.Screen> screens) {
        Map<Place, Group> groups = new HashMap<>();
        for (var screen : screens) {
            if (!isWanted(screen)) continue;
            var bookings = screen.bookings().stream().filter(booking -> counts(booking, screen)).toList();
            if (bookings.isEmpty()) continue;
            groups.computeIfAbsent(new Place(screen.place().country(), screen.venue()), Group::new).add(screen, bookings);
        }
        return groups.values();
    }

    private static boolean isWanted(Export.Screen screen) {
        var place = screen.place();
        return place.lat() >= 45 && place.lat() <= 62 && place.lon() >= -5 && place.lon() <= 25
                && !screen.tags().contains("dimmed")
                && screen.weeklyImpressions() >= MIN_WEEKLY
                && (screen.closedUntil() == null || screen.closedUntil().compareTo(PERIOD.from()) < 0);
    }

    private static boolean counts(Export.Booking booking, Export.Screen screen) {
        return (booking.status() == Export.Status.CONFIRMED || booking.status() == Export.Status.LIVE)
                && booking.from().compareTo(PERIOD.to()) <= 0
                && booking.to().compareTo(PERIOD.from()) >= 0
                && booking.cpmCents() >= screen.floorCents();
    }
}
