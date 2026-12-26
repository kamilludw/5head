package web;

import java.util.concurrent.Executors;
import org.eclipse.jetty.server.Server;
import org.eclipse.jetty.server.ServerConnector;
import org.eclipse.jetty.util.thread.QueuedThreadPool;

/** The little that the three services share. */
public final class Web {
    public static final Ok OK = new Ok(true);

    public record Ok(boolean ok) {}

    private Web() {}

    public static Router router() {
        var router = new Router();
        router.on("GET", "/healthz", _ -> OK);
        return router;
    }

    /** A server on {@code PORT} that handles every request on a virtual thread. */
    public static Server server() {
        var threads = new QueuedThreadPool();
        threads.setVirtualThreadsExecutor(Executors.newVirtualThreadPerTaskExecutor());
        var server = new Server(threads);
        var connector = new ServerConnector(server);
        connector.setPort(Integer.parseInt(System.getenv().getOrDefault("PORT", "8080")));
        server.addConnector(connector);
        return server;
    }
}
