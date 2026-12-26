import java.util.List;

record Report(String network, String exportedAt, Period period, int screens, int bookings, long revenueCents, List<Group> groups) {
    record Period(String from, String to) {}

    record Group(
            String country, String venue, int screens, int bookings, long impressions, long revenueCents, int campaigns, List<String> advertisers,
            List<ScreenResult> top) {}

    record ScreenResult(String code, String name, String city, String size, int bookings, long revenueCents) {}
}
