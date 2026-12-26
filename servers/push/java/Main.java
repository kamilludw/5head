import java.time.Duration;
import org.eclipse.jetty.server.Handler;
import org.eclipse.jetty.websocket.server.WebSocketUpgradeHandler;
import web.Web;

/** How many messages a slow client may fall behind before it is dropped. */
static final int QUEUE_LENGTH = 16;

void main() throws Exception {
    var server = Web.server();
    var sockets = WebSocketUpgradeHandler.from(server, container -> {
        container.addMapping("/ws", (_, _, _) -> new Echo());
        container.setMaxOutgoingFrames(QUEUE_LENGTH);
        container.setIdleTimeout(Duration.ZERO);
    });
    var events = new EventStreams(QUEUE_LENGTH);

    var router = Web.router();
    router.on("POST", "/broadcast", call -> {
        var message = call.text();
        for (var session : sockets.getServerWebSocketContainer().getOpenSessions()) Echo.send(session, message);
        events.broadcast(message);
        return Web.OK;
    });

    server.setHandler(new Handler.Sequence(sockets, events, router));
    server.start();
}
