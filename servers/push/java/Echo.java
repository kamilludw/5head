import org.eclipse.jetty.websocket.api.Callback;
import org.eclipse.jetty.websocket.api.Session;

/** Public, because Jetty looks its methods up by reflection. */
public final class Echo extends Session.Listener.AbstractAutoDemanding {
    @Override
    public void onWebSocketText(String message) {
        send(getSession(), message);
    }

    /** Doesn't wait. Drops the client if it has gone or has fallen too far behind. */
    static void send(Session session, String message) {
        session.sendText(message, Callback.from(() -> {}, _ -> session.disconnect()));
    }
}
