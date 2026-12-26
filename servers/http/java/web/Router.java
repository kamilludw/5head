package web;

import java.lang.System.Logger.Level;
import java.nio.ByteBuffer;
import java.util.HashMap;
import java.util.Map;
import org.eclipse.jetty.http.HttpHeader;
import org.eclipse.jetty.http.pathmap.PathMappings;
import org.eclipse.jetty.http.pathmap.UriTemplatePathSpec;
import org.eclipse.jetty.server.Handler;
import org.eclipse.jetty.server.Request;
import org.eclipse.jetty.server.Response;
import org.eclipse.jetty.util.Callback;

/** Finds the endpoint for a request and writes its answer as JSON. Unknown routes are 404. */
public final class Router extends Handler.Abstract {
    @FunctionalInterface
    public interface Endpoint {
        /** Returns the body of a 200. */
        Object answer(Call call) throws Exception;
    }

    private record Error(String error) {}

    private final Map<String, PathMappings<Endpoint>> endpoints = new HashMap<>();

    /** The path may have parameters, as in {@code /kv/{key}}. */
    public void on(String method, String path, Endpoint endpoint) {
        endpoints.computeIfAbsent(method, _ -> new PathMappings<>()).put(new UriTemplatePathSpec(path), endpoint);
    }

    @Override
    public boolean handle(Request request, Response response, Callback callback) {
        try {
            write(response, callback, 200, answer(request));
        } catch (HttpError e) {
            write(response, callback, e.status(), new Error(e.getMessage()));
        } catch (Exception e) {
            System.getLogger(Router.class.getName()).log(Level.ERROR, "The endpoint failed", e);
            write(response, callback, 500, new Error("internal"));
        }
        return true;
    }

    private Object answer(Request request) throws Exception {
        var path = Request.getPathInContext(request);
        var mappings = endpoints.get(request.getMethod());
        var match = mappings == null ? null : mappings.getMatched(path);
        if (match == null) throw HttpError.notFound();
        var parameters = match.getPathSpec() instanceof UriTemplatePathSpec template ? template.getPathParams(path) : Map.<String, String>of();
        return match.getResource().answer(new Call(request, parameters));
    }

    private static void write(Response response, Callback callback, int status, Object body) {
        response.setStatus(status);
        response.getHeaders().put(HttpHeader.CONTENT_TYPE, "application/json");
        response.write(true, ByteBuffer.wrap(Json.MAPPER.writeValueAsBytes(body)), callback);
    }
}
