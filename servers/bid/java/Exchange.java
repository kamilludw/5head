import java.net.http.HttpClient;
import java.time.Duration;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.Callable;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;
import web.Json;

/** Asks every DSP for a price and settles what has arrived at the deadline. */
final class Exchange {
    record BidRequest(String id, long screenId, long floorCents, long category) {}

    private final List<Dsp> dsps;
    private final Duration deadline;
    private final ExecutorService threads = Executors.newVirtualThreadPerTaskExecutor();
    // By default the client offers HTTP/2 in every request to a plain http address.
    private final HttpClient client = HttpClient.newBuilder().version(HttpClient.Version.HTTP_1_1).build();

    Exchange(List<Dsp> dsps, Duration deadline) {
        this.dsps = dsps;
        this.deadline = deadline;
    }

    Settlement bid(BidRequest request) throws InterruptedException {
        long start = System.nanoTime();
        var open = dsps.stream().filter(dsp -> dsp.breaker().allows(start)).toList();
        var payload = Json.MAPPER.writeValueAsBytes(request);
        var calls = open.stream().map(dsp -> (Callable<Outcome>) () -> dsp.ask(client, payload, request.floorCents())).toList();
        // At the deadline this interrupts the calls that are still waiting, which closes their connections.
        var answers = threads.invokeAll(calls, deadline.toNanos(), TimeUnit.NANOSECONDS);

        long end = System.nanoTime();
        var outcomes = new ArrayList<Outcome>(open.size());
        for (int i = 0; i < open.size(); i++) {
            var answer = answers.get(i);
            var outcome = answer.state() == Future.State.SUCCESS ? answer.resultNow() : new Outcome.Failure();
            open.get(i).breaker().record(!(outcome instanceof Outcome.Failure), end);
            outcomes.add(outcome);
        }
        return Settlement.of(request.id(), request.floorCents(), outcomes, dsps.size() - open.size());
    }
}
