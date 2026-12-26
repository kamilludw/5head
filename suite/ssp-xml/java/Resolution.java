import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.Optional;
import lib.Hash;

/** What the documents of a chain add up to. */
final class Resolution {
    private static final int MAX_WRAPPERS = 5;

    private sealed interface Ending {}

    private record Play(String system, Ad.Inline inline, Ad.Linear linear, Ad.Media media) implements Ending {}

    private record Malformed(XmlException.Fault fault) implements Ending {}

    private enum Failure implements Ending { MISSING, EMPTY, REFUSED, TOO_DEEP, NO_MEDIA }

    private final Ending ending;
    private int documents;
    private final List<String> impressions = new ArrayList<>();
    private final List<Ad.Tracking> trackings = new ArrayList<>();
    private final List<String> errors = new ArrayList<>();

    Resolution(AdServer server, AdServer.Request request) {
        ending = follow(server, request);
    }

    private Ending follow(AdServer server, AdServer.Request request) {
        String url = request.url();
        boolean mayFollow = true;
        while (documents <= MAX_WRAPPERS) {
            String xml = server.get(url);
            if (xml == null) return Failure.MISSING;
            documents++;
            Ad ad;
            try {
                ad = AdReader.read(xml);
            } catch (XmlException e) {
                return new Malformed(e.fault());
            }
            if (ad == null) return Failure.EMPTY;
            impressions.addAll(ad.impressions());
            trackings.addAll(ad.linear().trackings);
            errors.addAll(ad.errors());
            switch (ad.body()) {
                case Ad.Inline inline -> {
                    var media = pickMedia(ad.linear().media, request);
                    return media.isPresent() ? new Play(ad.system(), inline, ad.linear(), media.get()) : Failure.NO_MEDIA;
                }
                case Ad.Wrapper wrapper -> {
                    if (!mayFollow) return Failure.REFUSED;
                    mayFollow = wrapper.mayFollow();
                    url = wrapper.next();
                }
            }
        }
        return Failure.TOO_DEEP;
    }

    /** The playable file nearest to the screen in size, then the one with the highest bit rate, then the first. */
    private static Optional<Ad.Media> pickMedia(List<Ad.Media> files, AdServer.Request request) {
        var screen = request.screen();
        Comparator<Ad.Media> nearest = Comparator.comparingInt(file -> Math.abs(file.width() - screen.width()) + Math.abs(file.height() - screen.height()));
        return files.stream()
                .filter(file -> file.kind().equals("video/mp4") && !file.streaming() && file.bitrate() <= request.maxBitrate())
                .filter(file -> (file.height() > file.width()) == (screen.height() > screen.width()))
                .min(nearest.thenComparing(Comparator.comparingInt(Ad.Media::bitrate).reversed()));
    }

    void addTo(Hash hash) {
        hash.add(number());
        hash.add(documents);
        hash.add(ending instanceof Malformed(var fault) ? fault.ordinal() + 1 : 0);
        hash.add(impressions.size());
        impressions.forEach(hash::addString);
        hash.add(trackings.size());
        for (var tracking : trackings) {
            hash.addString(tracking.event());
            hash.addString(tracking.url());
        }
        if (!(ending instanceof Play(var system, var inline, var linear, var media))) {
            hash.add(errors.size());
            for (var url : errors) hash.addString(url.replace("[ERRORCODE]", errorCode()));
            return;
        }
        hash.addString(system);
        hash.addString(inline.title());
        hash.addString(inline.advertiser());
        hash.add(inline.priceCents());
        hash.add(linear.seconds);
        hash.addString(linear.clickThrough);
        hash.addString(media.url());
        hash.add(media.bitrate());
    }

    private int number() {
        return switch (ending) {
            case Play _ -> 0;
            case Failure.MISSING -> 1;
            case Malformed _ -> 2;
            case Failure.EMPTY -> 3;
            case Failure.REFUSED -> 4;
            case Failure.TOO_DEEP -> 5;
            case Failure.NO_MEDIA -> 6;
        };
    }

    private String errorCode() {
        return switch (ending) {
            case Play _ -> throw new IllegalStateException("The chain did not fail.");
            case Failure.MISSING -> "301";
            case Malformed _ -> "100";
            case Failure.EMPTY -> "303";
            case Failure.REFUSED, Failure.TOO_DEEP -> "302";
            case Failure.NO_MEDIA -> "403";
        };
    }
}
