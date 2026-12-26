import java.util.concurrent.Executors;
import org.eclipse.jetty.server.HttpConfiguration;
import org.eclipse.jetty.server.HttpConnectionFactory;
import org.eclipse.jetty.server.Server;
import org.eclipse.jetty.server.ServerConnector;
import org.eclipse.jetty.util.thread.QueuedThreadPool;

record Health(boolean ok) {}

static String environment(String name) {
    var value = System.getenv(name);
    if (value == null) throw new IllegalStateException(name + " is not set");
    return value;
}

void main() throws Exception {
    var database = new Database(environment("DATABASE_URL"), Integer.parseInt(System.getenv().getOrDefault("POOL_SIZE", "16")));
    var tokens = new Tokens(environment("AUTH_SECRET"));

    var router = new Router();
    router.on("GET", "/healthz", _ -> Reply.json(200, new Health(true)));
    new Markets(database).register(router);
    new Trading(database, tokens).register(router);

    // Every request is handled on a virtual thread.
    var threads = new QueuedThreadPool();
    threads.setVirtualThreadsExecutor(Executors.newVirtualThreadPerTaskExecutor());
    var server = new Server(threads);
    var http = new HttpConfiguration();
    // Otherwise a token that differs from the connection's previous one only in case is taken for the same.
    http.setHeaderCacheCaseSensitive(true);
    var connector = new ServerConnector(server, new HttpConnectionFactory(http));
    connector.setPort(Integer.parseInt(System.getenv().getOrDefault("PORT", "8080")));
    server.addConnector(connector);
    server.setHandler(router);
    server.start();
}
