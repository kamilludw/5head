import com.fasterxml.jackson.annotation.JsonProperty;
import java.util.List;

record Export(String network, String exportedAt, List<Screen> screens) {
    /** @param closedUntil a day, or null */
    record Screen(
            String code, String name, Place place, String venue, Size size, int floorCents, int weeklyImpressions, String closedUntil,
            List<String> tags, List<Booking> bookings) {}

    record Place(String country, String city, double lat, double lon) {}

    record Size(int width, int height) {}

    /** Days are written YYYY-MM-DD; {@code from} and {@code to} are both included. */
    record Booking(String campaign, String advertiser, Status status, String from, String to, double share, int cpmCents) {}

    enum Status {
        @JsonProperty("draft") DRAFT,
        @JsonProperty("confirmed") CONFIRMED,
        @JsonProperty("live") LIVE,
        @JsonProperty("cancelled") CANCELLED,
    }
}
