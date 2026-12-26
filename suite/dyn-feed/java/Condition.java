import java.util.List;

sealed interface Condition {
    int SOON = 4 * 3600;

    record SkyIs(List<Feeds.Sky> any) implements Condition {}

    record Temperature(int from, int to) implements Condition {}

    record MatchLive() implements Condition {}

    record MatchSoon() implements Condition {}

    record InStock(int atLeast) implements Condition {}

    record Discount(int atLeastPct) implements Condition {}

    record Hours(int from, int to) implements Condition {}

    record VenueIs(List<String> any) implements Condition {}

    /** False if it is about absent data. */
    default boolean holds(Live live) {
        return switch (this) {
            case SkyIs(var any) -> live.weather() != null && any.contains(live.weather().sky());
            case Temperature(int from, int to) -> live.weather() != null && live.weather().tempDeci() >= from && live.weather().tempDeci() < to;
            case MatchLive() -> live.match() != null && live.match().isLive();
            case MatchSoon() -> live.match() != null && !live.match().isLive() && live.match().kickoff() - live.now() <= SOON;
            case InStock(int atLeast) -> live.available() != null && live.available() >= atLeast;
            case Discount(int atLeastPct) -> live.price() != null && live.price().discountPct() >= atLeastPct;
            case Hours(int from, int to) -> live.hour() >= from && live.hour() < to;
            case VenueIs(var any) -> any.contains(live.venue());
        };
    }
}
