import java.util.ArrayList;
import lib.Bench;
import lib.Hash;
import lib.Pool;
import lib.Rng;

static final int CHAINS = 1000;

void main(String[] args) {
    var pool = Pool.make(2000, 5);

    Bench.run(args, i -> {
        var server = new AdServer(new Rng(i), i);
        var requests = new ArrayList<AdServer.Request>(CHAINS);
        for (int chain = 0; chain < CHAINS; chain++) requests.add(server.publish(pool, chain));
        var hash = new Hash();
        for (var request : requests) new Resolution(server, request).addTo(hash);
        return hash.value();
    });
}
