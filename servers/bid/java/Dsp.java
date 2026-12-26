import java.io.IOException;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpRequest.BodyPublishers;
import java.net.http.HttpResponse.BodyHandlers;
import web.Json;

record Dsp(int index, URI uri, Breaker breaker) {
    private record Answer(long priceCents, String adId) {}

    /** Throws if the connection breaks or the answer isn't what it should be. */
    Outcome ask(HttpClient client, byte[] payload, long floorCents) throws IOException, InterruptedException {
        var request = HttpRequest.newBuilder(uri).header("Content-Type", "application/json").POST(BodyPublishers.ofByteArray(payload)).build();
        var response = client.send(request, BodyHandlers.ofByteArray());
        if (response.statusCode() == 204) return new Outcome.NoBid();
        if (response.statusCode() != 200) return new Outcome.Failure();
        var answer = Json.MAPPER.readValue(response.body(), Answer.class);
        return answer.priceCents() < floorCents ? new Outcome.NoBid() : new Outcome.Bid(index, answer.adId(), answer.priceCents());
    }
}
