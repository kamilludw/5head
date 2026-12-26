import java.io.IOException;
import java.lang.System.Logger.Level;
import java.util.HashMap;
import java.util.Map;
import org.eclipse.jetty.http.pathmap.PathMappings;
import org.eclipse.jetty.http.pathmap.UriTemplatePathSpec;
import org.eclipse.jetty.server.Handler;
import org.eclipse.jetty.server.Request;
import org.eclipse.jetty.server.Response;
import org.eclipse.jetty.util.Callback;

/** Finds the endpoint for a request, and answers with an error if it throws or if there is none. */
final class Router extends Handler.Abstract {
    @FunctionalInterface
    interface Endpoint {
        Reply answer(Call call) throws Exception;
    }

    private record Error(String error) {}

    private final Map<String, PathMappings<Endpoint>> endpoints = new HashMap<>();

    /** The path may have parameters, as in {@code /markets/{id}}. */
    void on(String method, String path, Endpoint endpoint) {
        endpoints.computeIfAbsent(method, _ -> new PathMappings<>()).put(new UriTemplatePathSpec(path), endpoint);
    }

    @Override
    public boolean handle(Request request, Response response, Callback callback) throws Exception {
        try {
            answer(request).send(response, callback);
        } catch (ApiException e) {
            Reply.json(e.reason.status, new Error(e.reason.code())).send(response, callback);
        } catch (IOException e) {
            // The client has gone.
            callback.failed(e);
        } catch (Exception e) {
            System.getLogger(Router.class.getName()).log(Level.ERROR, "The endpoint failed", e);
            // Once the 200 has gone out, a cut connection is the only way left to report an error.
            if (response.isCommitted()) callback.failed(e);
            else Reply.json(500, new Error("internal")).send(response, callback);
        }
        return true;
    }

    private Reply answer(Request request) throws Exception {
        var path = Request.getPathInContext(request);
        var mappings = endpoints.get(request.getMethod());
        var match = mappings == null ? null : mappings.getMatched(path);
        if (match == null) throw new ApiException(ApiException.Reason.NOT_FOUND);
        var parameters = match.getPathSpec() instanceof UriTemplatePathSpec template ? template.getPathParams(path) : Map.<String, String>of();
        return match.getResource().answer(new Call(request, parameters, Request.extractQueryParameters(request)));
    }
}
