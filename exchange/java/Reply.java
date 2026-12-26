import java.nio.ByteBuffer;
import org.eclipse.jetty.http.HttpHeader;
import org.eclipse.jetty.server.Response;
import org.eclipse.jetty.util.Callback;

/** Writes the whole answer and completes the callback. */
@FunctionalInterface
interface Reply {
    void send(Response response, Callback callback) throws Exception;

    static Reply json(int status, Object body) {
        return (response, callback) -> {
            var bytes = Json.MAPPER.writeValueAsBytes(body);
            response.setStatus(status);
            response.getHeaders().put(HttpHeader.CONTENT_TYPE, "application/json");
            response.write(true, ByteBuffer.wrap(bytes), callback);
        };
    }
}
