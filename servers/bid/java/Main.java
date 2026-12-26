import java.net.URI;
import java.time.Duration;
import java.util.ArrayList;
import web.Web;

void main() throws Exception {
    var dsps = new ArrayList<Dsp>();
    for (var url : System.getenv().getOrDefault("DSPS", "").split(",")) {
        if (!url.isEmpty()) dsps.add(new Dsp(dsps.size(), URI.create(url), new Breaker()));
    }
    var deadline = Duration.ofMillis(Long.parseLong(System.getenv().getOrDefault("DEADLINE_MS", "50")));
    var exchange = new Exchange(dsps, deadline);

    var router = Web.router();
    router.on("POST", "/bid", call -> exchange.bid(call.body(Exchange.BidRequest.class)));

    var server = Web.server();
    server.setHandler(router);
    server.start();
}
