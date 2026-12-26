import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.Set;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.BlockingQueue;
import java.util.concurrent.ConcurrentHashMap;
import org.eclipse.jetty.http.HttpHeader;
import org.eclipse.jetty.http.HttpMethod;
import org.eclipse.jetty.io.Content;
import org.eclipse.jetty.server.Handler;
import org.eclipse.jetty.server.Request;
import org.eclipse.jetty.server.Response;
import org.eclipse.jetty.util.BufferUtil;
import org.eclipse.jetty.util.Callback;

/** Server-sent events at /events. Each client has a virtual thread that waits for messages and writes them. */
final class EventStreams extends Handler.Abstract {
    private record Client(Thread writer, BlockingQueue<String> queue) {}

    private final int queueLength;
    private final Set<Client> clients = ConcurrentHashMap.newKeySet();

    /** A client that has {@code queueLength} messages waiting when the next one comes is dropped. */
    EventStreams(int queueLength) {
        this.queueLength = queueLength;
    }

    void broadcast(String message) {
        for (var client : clients) {
            if (!client.queue().offer(message)) client.writer().interrupt();
        }
    }

    @Override
    public boolean handle(Request request, Response response, Callback callback) {
        if (!HttpMethod.GET.is(request.getMethod()) || !Request.getPathInContext(request).equals("/events")) return false;
        response.getHeaders().put(HttpHeader.CONTENT_TYPE, "text/event-stream").put(HttpHeader.CACHE_CONTROL, "no-cache");
        var client = new Client(Thread.currentThread(), new ArrayBlockingQueue<>(queueLength));
        var connection = request.getConnectionMetaData().getConnection().getEndPoint();
        connection.setIdleTimeout(0);
        // The client has nothing more to say, so its connection becomes readable when it leaves.
        connection.tryFillInterested(Callback.from(client.writer()::interrupt, _ -> client.writer().interrupt()));
        clients.add(client);
        try {
            Content.Sink.write(response, false, BufferUtil.EMPTY_BUFFER);
            while (true) {
                var event = "data: " + client.queue().take() + "\n\n";
                Content.Sink.write(response, false, StandardCharsets.UTF_8.encode(event));
            }
        } catch (IOException | InterruptedException e) {
            callback.failed(e);
            return true;
        } finally {
            clients.remove(client);
        }
    }
}
