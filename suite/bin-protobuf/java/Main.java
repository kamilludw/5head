import lib.Bench;
import lib.Hash;
import lib.Rng;

static final int REQUESTS = 2048;
static final int PER_ITERATION = 16_000;
static final long NOW_US = 1_798_000_000_000_000L;

static Writer encode(Request request, Trace trace) {
    var writer = new Writer();
    request.write(writer);
    trace.write(writer);
    return writer;
}

static void hashRequest(Hash hash, Request request, boolean withText) {
    var screen = request.screen();
    hash.addFloat(request.receivedUs());
    hash.add(request.test() ? 1 : 0);
    hash.add((int) screen.latMicro());
    hash.add((int) screen.lonMicro());
    hash.add((int) screen.width());
    hash.add((int) screen.height());
    hash.add(request.spots().size());
    for (var spot : request.spots()) {
        hash.add((int) spot.id());
        hash.addFloat(spot.floor());
        hash.addFloat(spot.impressions());
        hash.add(spot.durationsMs().length);
        for (long duration : spot.durationsMs()) hash.add((int) duration);
        hash.add(spot.deals().size());
        for (var deal : spot.deals()) {
            hash.addFloat(deal.price());
            hash.addFloat(deal.balanceMicros());
            if (withText) hash.addString(deal.id());
        }
    }
    hash.add(request.blockedCategories().length);
    for (long category : request.blockedCategories()) hash.add((int) category);
    hash.add(request.blockedDomains().size());
    if (!withText) return;
    hash.addString(request.id());
    hash.addString(screen.code());
    hash.addString(screen.place());
    for (var domain : request.blockedDomains()) hash.addString(domain);
    hash.addBytes(screen.token());
}

void main(String[] args) {
    var inputs = Inputs.make(REQUESTS);

    Bench.run(args, i -> {
        var rng = new Rng(i);
        int start = rng.below(REQUESTS);
        var hash = new Hash();
        for (int k = 0; k < PER_ITERATION; k++) {
            var input = inputs.get((start + k) % REQUESTS);
            var encoded = encode(input.request().receivedAt(NOW_US + 60_000_000L * i + 1000L * k), input.trace());
            hash.add(encoded.size());
            if (k % 32 == 31) {
                int at = rng.below(encoded.size());
                encoded.bytes()[at] = (byte) rng.below(256);
            }
            try {
                var decoded = Request.read(new Reader(encoded.bytes(), encoded.size()));
                hash.add(0);
                hashRequest(hash, decoded, i % 8 == 7);
            } catch (DecodeException e) {
                hash.add(e.fault.ordinal() + 1);
            }
        }
        return hash.value();
    });
}
