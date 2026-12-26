import java.util.ArrayList;
import java.util.List;
import java.util.Optional;
import java.util.OptionalLong;
import tools.jackson.core.JacksonException;

final class Translator {
    private static final long MIN_TIMEOUT_MS = 80;
    private static final long NETWORK_MARGIN_MS = 20;
    private static final long DEFAULT_FLOOR_MICROS = 500_000;

    private Translator() {}

    static Reply translate(byte[] text, long receivedAt) {
        BidRequest request;
        try {
            request = Json.MAPPER.readValue(text, BidRequest.class);
        } catch (JacksonException _) {
            request = null;
        }
        // The text may also be a mere null.
        if (request == null) return new Reply.Rejection(Optional.empty(), Reply.Reason.MALFORMED);
        if (request.id().isEmpty()) return new Reply.Rejection(Optional.empty(), Reply.Reason.MISSING_ID);
        var dooh = request.dooh();
        var code = dooh.flatMap(BidRequest.Dooh::id);
        if (dooh.isEmpty() || code.isEmpty()) return new Reply.Rejection(request.id(), Reply.Reason.MISSING_SCREEN);
        long timeout = request.tmax().orElse(300);
        if (timeout < MIN_TIMEOUT_MS) return new Reply.Rejection(request.id(), Reply.Reason.TIMEOUT_TOO_SHORT);
        var auction = auctionOf(request.at().orElse(2));
        if (auction.isEmpty()) return new Reply.Rejection(request.id(), Reply.Reason.UNSUPPORTED_AUCTION);
        String currency = request.cur().flatMap(all -> all.stream().findFirst()).orElse("EUR");
        if (eurRate(currency).isEmpty()) return new Reply.Rejection(request.id(), Reply.Reason.UNSUPPORTED_CURRENCY);
        var venue = dooh.get().venuetype().orElse(List.of()).stream().flatMap(name -> venueOf(name).stream()).findFirst();
        if (venue.isEmpty()) return new Reply.Rejection(request.id(), Reply.Reason.UNKNOWN_VENUE);

        var size = request.device().flatMap(device -> Size.of(device.w(), device.h()));
        var spots = new ArrayList<Reply.Spot>();
        for (var imp : request.imp().orElse(List.of())) {
            var spot = makeSpot(imp, auction.get(), currency, receivedAt);
            if (spot.isEmpty()) continue;
            spots.add(spot.get());
            size = size.or(() -> imp.video().isPresent()
                    ? imp.video().flatMap(video -> Size.of(video.w(), video.h()))
                    : imp.banner().flatMap(banner -> Size.of(banner.w(), banner.h())));
        }
        if (spots.isEmpty()) return new Reply.Rejection(request.id(), Reply.Reason.NO_USABLE_SPOT);

        var geo = request.device().flatMap(BidRequest.Device::geo);
        var screen = new Reply.PartnerScreen(
                code.get(), dooh.get().name(), dooh.get().publisher().flatMap(BidRequest.Publisher::id), venue.get(),
                geo.flatMap(BidRequest.Geo::country).flatMap(Translator::countryOf), geo.flatMap(BidRequest.Geo::city),
                geo.map(BidRequest.Geo::lat).orElse(OptionalLong.empty()), geo.map(BidRequest.Geo::lon).orElse(OptionalLong.empty()),
                size.map(Size::resolution), size.map(Size::orientation));
        var categories = request.bcat().orElse(List.of()).stream().flatMap(category -> categoryOf(category).stream()).distinct().toList();
        var nodes = request.source().flatMap(BidRequest.Source::schain).map(BidRequest.SupplyChain::nodes).orElse(List.of());
        var totals = new Reply.Totals(
                spots.size(), spots.stream().mapToLong(Reply.Spot::impressionsMilli).sum(),
                spots.stream().mapToLong(spot -> scale(spot.floorMicros(), spot.impressionsMilli())).sum());
        return new Reply.PartnerRequest(
                request.id().get(), receivedAt, receivedAt + timeout - NETWORK_MARGIN_MS, auction.get(), "EUR", request.test().orElse(0) == 1, screen, spots,
                new Reply.Blocked(categories, request.badv().orElse(List.of())), nodes.stream().map(node -> node.asi() + "/" + node.sid()).toList(), totals);
    }

    private record Size(String resolution, Reply.Orientation orientation) {
        static Optional<Size> of(OptionalLong width, OptionalLong height) {
            if (width.isEmpty() || height.isEmpty()) return Optional.empty();
            long w = width.getAsLong();
            long h = height.getAsLong();
            return Optional.of(new Size(w + "x" + h, h > w ? Reply.Orientation.PORTRAIT : Reply.Orientation.LANDSCAPE));
        }
    }

    /** Empty if the spot is not usable. */
    private static Optional<Reply.Spot> makeSpot(BidRequest.Imp imp, Reply.Auction auction, String currency, long receivedAt) {
        Reply.Media media;
        List<String> mimes;
        var seconds = new Reply.Range(5, 15);
        if (imp.video().isPresent()) {
            var video = imp.video().get();
            media = Reply.Media.VIDEO;
            mimes = video.mimes();
            seconds = new Reply.Range(video.minduration().orElse(5), video.maxduration().orElse(15));
        } else if (imp.banner().isPresent()) {
            media = Reply.Media.IMAGE;
            mimes = imp.banner().get().mimes();
        } else {
            return Optional.empty();
        }
        var rate = eurRate(imp.bidfloorcur().orElse(currency));
        if (rate.isEmpty() || imp.bidfloor().orElse(0) < 0 || seconds.from() > seconds.to()) return Optional.empty();
        long floor = inEur(imp.bidfloor(), rate.getAsLong(), DEFAULT_FLOOR_MICROS);
        var deals = imp.pmp().flatMap(BidRequest.Pmp::deals).orElse(List.of()).stream()
                .map(deal -> new Reply.PartnerDeal(
                        deal.id(), inEur(deal.bidfloor(), rate.getAsLong(), floor),
                        deal.at().isPresent() ? auctionOf(deal.at().getAsLong()).orElse(auction) : auction, deal.wseat().orElse(List.of())))
                .toList();
        return Optional.of(new Reply.Spot(
                imp.id(), media, mimes, seconds, floor, imp.qty().map(BidRequest.Quantity::multiplier).orElse(1000L),
                imp.dt().isPresent() ? imp.dt().getAsLong() * 1000 : receivedAt + 60_000,
                imp.pmp().isEmpty() || imp.pmp().get().privateAuction().orElse(0) != 1, deals));
    }

    private static long inEur(OptionalLong price, long rate, long otherwise) {
        return price.isPresent() ? scale(price.getAsLong(), rate) : otherwise;
    }

    /** {@code a * b / 1_000_000}, rounded down for positive numbers. */
    private static long scale(long a, long b) {
        return a * b / 1_000_000;
    }

    private static Optional<Reply.Auction> auctionOf(long code) {
        if (code == 1) return Optional.of(Reply.Auction.FIRST_PRICE);
        if (code == 2) return Optional.of(Reply.Auction.SECOND_PRICE);
        if (code == 3) return Optional.of(Reply.Auction.FIXED);
        return Optional.empty();
    }

    private static OptionalLong eurRate(String currency) {
        return switch (currency) {
            case "EUR" -> OptionalLong.of(1_000_000);
            case "GBP" -> OptionalLong.of(1_172_000);
            case "DKK" -> OptionalLong.of(134_000);
            case "NOK" -> OptionalLong.of(85_300);
            case "SEK" -> OptionalLong.of(88_100);
            default -> OptionalLong.empty();
        };
    }

    private static Optional<String> venueOf(String name) {
        return Optional.ofNullable(switch (name) {
            case "transit.airports" -> "airport";
            case "transit.buses.shelter" -> "bus_shelter";
            case "transit.subway" -> "metro";
            case "transit.train_stations" -> "rail";
            case "retail.gas_stations" -> "petrol";
            case "retail.grocery" -> "supermarket";
            case "retail.malls" -> "mall";
            case "retail.convenience" -> "retail";
            case "outdoor.urban_panels" -> "street";
            case "health.gyms" -> "gym";
            case "education.colleges" -> "university";
            case "office.lobbies" -> "office";
            case "leisure.bars" -> "pub";
            case "leisure.cafes" -> "cafe";
            case "leisure.cinemas" -> "cinema";
            case "leisure.stadiums" -> "stadium";
            default -> null;
        });
    }

    private static Optional<String> countryOf(String code) {
        return Optional.ofNullable(switch (code) {
            case "AUT" -> "AT";
            case "BEL" -> "BE";
            case "DNK" -> "DK";
            case "EST" -> "EE";
            case "ESP" -> "ES";
            case "FIN" -> "FI";
            case "FRA" -> "FR";
            case "GBR" -> "GB";
            case "IRL" -> "IE";
            case "NLD" -> "NL";
            case "NOR" -> "NO";
            case "SWE" -> "SE";
            default -> null;
        });
    }

    /** By the part before the dash. */
    private static Optional<String> categoryOf(String code) {
        int dash = code.indexOf('-');
        return Optional.ofNullable(switch (dash == -1 ? code : code.substring(0, dash)) {
            case "IAB7" -> "health";
            case "IAB8" -> "alcohol";
            case "IAB9" -> "gambling";
            case "IAB11" -> "politics";
            case "IAB14" -> "dating";
            case "IAB23" -> "religion";
            case "IAB25" -> "adult";
            default -> null;
        });
    }
}
