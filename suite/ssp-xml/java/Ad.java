import java.util.ArrayList;
import java.util.List;

record Ad(String id, String system, List<String> errors, List<String> impressions, Linear linear, Body body) {
    record Tracking(String event, String url) {}

    record Media(String kind, boolean streaming, int width, int height, int bitrate, String url) {}

    /** What a creative holds; a wrapper's has trackings only. */
    static final class Linear {
        int seconds;
        String clickThrough = "";
        final List<Tracking> trackings = new ArrayList<>();
        final List<Media> media = new ArrayList<>();
    }

    sealed interface Body {}

    record Wrapper(String next, boolean mayFollow) implements Body {}

    record Inline(String title, String advertiser, int priceCents) implements Body {}
}
