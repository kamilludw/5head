import com.fasterxml.jackson.annotation.JsonFormat;
import com.fasterxml.jackson.annotation.JsonInclude;
import com.fasterxml.jackson.annotation.JsonProperty;
import java.util.List;
import java.util.Optional;
import java.util.OptionalLong;

/** The outgoing dialect. */
sealed interface Reply {
    @JsonInclude(JsonInclude.Include.NON_ABSENT)
    record Rejection(Optional<String> requestId, Reason rejected) implements Reply {}

    record PartnerRequest(
            String requestId, long receivedAt, long respondBy, Auction auction, String currency, boolean test, PartnerScreen screen, List<Spot> spots,
            Blocked blocked, List<String> sellers, Totals totals) implements Reply {}

    @JsonInclude(JsonInclude.Include.NON_ABSENT)
    record PartnerScreen(
            String code, Optional<String> name, Optional<String> publisher, String venue, Optional<String> country, Optional<String> city,
            OptionalLong lat, OptionalLong lon, Optional<String> resolution, Optional<Orientation> orientation) {}

    record Spot(
            String spot, Media media, List<String> mimes, Range seconds, long floorMicros, long impressionsMilli, long playAt, boolean open,
            List<PartnerDeal> deals) {}

    @JsonFormat(shape = JsonFormat.Shape.ARRAY)
    record Range(long from, long to) {}

    record PartnerDeal(String deal, long floorMicros, Auction pricing, List<String> seats) {}

    record Blocked(List<String> categories, List<String> advertisers) {}

    record Totals(int spots, long impressionsMilli, long minSpendMicros) {}

    enum Reason {
        @JsonProperty("malformed") MALFORMED,
        @JsonProperty("missing_id") MISSING_ID,
        @JsonProperty("missing_screen") MISSING_SCREEN,
        @JsonProperty("timeout_too_short") TIMEOUT_TOO_SHORT,
        @JsonProperty("unsupported_auction") UNSUPPORTED_AUCTION,
        @JsonProperty("unsupported_currency") UNSUPPORTED_CURRENCY,
        @JsonProperty("unknown_venue") UNKNOWN_VENUE,
        @JsonProperty("no_usable_spot") NO_USABLE_SPOT
    }

    enum Auction {
        @JsonProperty("first_price") FIRST_PRICE,
        @JsonProperty("second_price") SECOND_PRICE,
        @JsonProperty("fixed") FIXED
    }

    enum Orientation {
        @JsonProperty("portrait") PORTRAIT,
        @JsonProperty("landscape") LANDSCAPE
    }

    enum Media {
        @JsonProperty("video") VIDEO,
        @JsonProperty("image") IMAGE
    }
}
