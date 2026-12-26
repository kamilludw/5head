import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import lib.Rng;
import lib.Screen;

/** The documents by URL. */
final class AdServer {
    record Request(Screen screen, int maxBitrate, String url) {}

    private record Size(int width, int height) {}

    private static final List<String> SYSTEMS = List.of("Ad Relay", "Bits & Bids", "Réseau d'écrans", "Open <Screen> Exchange");
    private static final List<String> TITLES = List.of(
            "Summer \"sale\": 20% off",
            "Café & bar",
            "Nybagt brød <hver dag>",
            "L'été arrive",
            "Kaffee für 2 €",
            "Grand opening 🎉 on Friday",
            "Winter tyres",
            "Zażółć gęślą jaźń");
    private static final List<String> ADVERTISERS = List.of("Bakery", "Corner Café", "Møbler & Lys", "Tyres > Wheels", "City Zoo", "Farmer's Market");
    private static final List<String> EVENTS = List.of("start", "firstQuartile", "midpoint", "thirdQuartile", "complete");
    private static final List<Integer> LENGTHS = List.of(10, 15, 20, 30);
    private static final List<String> TYPES = List.of("video/mp4", "video/mp4", "video/webm", "image/jpeg");
    private static final List<Size> SIZES = List.of(
            new Size(1080, 1920), new Size(1920, 1080), new Size(768, 1366), new Size(1366, 768),
            new Size(1280, 720), new Size(540, 960), new Size(2160, 3840), new Size(3840, 2160));

    private final Map<String, String> documents = new HashMap<>();
    private final Rng rng;
    private final int round;

    AdServer(Rng rng, int round) {
        this.rng = rng;
        this.round = round;
    }

    /** Null if there is no such document. */
    String get(String url) {
        return documents.get(url);
    }

    /** Puts the documents of one chain on the server. */
    Request publish(List<Screen> pool, int chain) {
        var screen = pick(pool);
        int maxBitrate = 4000 + rng.below(8000);
        int wrappers = rng.below(4);
        if (rng.below(50) == 0) wrappers = 7;
        int flaw = rng.below(40);
        for (int hop = 0; hop <= wrappers; hop++) {
            boolean isLast = hop == wrappers;
            var ad = drawAd(chain, hop, isLast ? null : urlOf(chain, hop + 1));
            var style = new XmlWriter.Style(rng.below(2) == 0, rng.below(2) == 0);
            String xml = AdWriter.write(isLast && flaw == 1 ? null : ad, style);
            if (!isLast) documents.put(urlOf(chain, hop), xml);
            else if (flaw != 0) documents.put(urlOf(chain, hop), damage(xml, flaw));
        }
        return new Request(screen, maxBitrate, urlOf(chain, 0));
    }

    private String urlOf(int chain, int hop) {
        return "https://ads.example/v?chain=" + chain + "&hop=" + hop + "&t=" + round;
    }

    private <T> T pick(List<T> from) {
        return from.get(rng.below(from.size()));
    }

    private String trackUrl(String kind, String id) {
        return "https://track.example/" + kind + "?ad=" + id + "&r=" + Integer.toHexString(rng.next());
    }

    /** @param next the URL a wrapper points to; null for an inline ad */
    private Ad drawAd(int chain, int hop, String next) {
        String id = chain + "-" + hop;
        String system = pick(SYSTEMS);
        var errors = new ArrayList<String>();
        for (int n = rng.below(2); n > 0; n--) errors.add(trackUrl("error", id) + "&code=[ERRORCODE]");
        var impressions = new ArrayList<String>();
        for (int n = 1 + rng.below(3); n > 0; n--) impressions.add(trackUrl("impression", id));
        var linear = new Ad.Linear();
        for (var event : EVENTS) linear.trackings.add(new Ad.Tracking(event, trackUrl(event, id)));
        if (next != null) {
            return new Ad(id, system, errors, impressions, linear, new Ad.Wrapper(next, rng.below(20) != 0));
        }
        var inline = new Ad.Inline(pick(TITLES), pick(ADVERTISERS), 50 + rng.below(5000));
        linear.seconds = pick(LENGTHS);
        linear.clickThrough = trackUrl("click", id);
        int files = 6 + rng.below(8);
        for (int k = 0; k < files; k++) linear.media.add(drawMedia("https://cdn.example/" + chain + "/" + k));
        return new Ad(id, system, errors, impressions, linear, inline);
    }

    private Ad.Media drawMedia(String url) {
        String kind = pick(TYPES);
        boolean streaming = rng.below(5) == 0;
        var size = pick(SIZES);
        int bitrate = 500 + rng.below(100) * 100;
        return new Ad.Media(kind, streaming, size.width(), size.height(), bitrate, url + "?w=" + size.width() + "&h=" + size.height());
    }

    private static String damage(String xml, int flaw) {
        return switch (flaw) {
            case 2 -> xml.substring(0, xml.lastIndexOf("</Creative>"));
            case 3 -> xml.replaceFirst("</AdSystem>", "</AdSytem>");
            case 4 -> xml.replaceFirst("<AdSystem>", "<AdSystem>&nbsp;");
            case 5 -> xml.replaceFirst("bitrate=\"", "bitrate=\"x");
            default -> xml;
        };
    }
}
