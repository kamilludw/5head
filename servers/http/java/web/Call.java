package web;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.Map;
import org.eclipse.jetty.io.Content;
import org.eclipse.jetty.server.Request;
import tools.jackson.core.JacksonException;

/** A request and the parameters in its path. */
public record Call(Request request, Map<String, String> parameters) {
    public String parameter(String name) {
        return parameters.get(name);
    }

    public String text() throws IOException {
        return Content.Source.asString(request, StandardCharsets.UTF_8);
    }

    public <T> T body(Class<T> type) throws IOException, HttpError {
        try {
            T body = Json.MAPPER.readValue(Content.Source.asInputStream(request), type);
            if (body != null) return body;
        } catch (JacksonException e) {
            // The answer is the same as for null.
        }
        throw HttpError.badRequest();
    }
}
