import java.io.IOException;
import java.util.Map;
import java.util.regex.Pattern;
import org.eclipse.jetty.http.HttpHeader;
import org.eclipse.jetty.io.Content;
import org.eclipse.jetty.server.Request;
import org.eclipse.jetty.util.Fields;
import tools.jackson.core.JacksonException;

/** A request, with what its path and its query hold. */
record Call(Request request, Map<String, String> path, Fields query) {
    private static final Pattern ID = Pattern.compile("[1-9][0-9]{0,8}");
    private static final Pattern DIGITS = Pattern.compile("[0-9]{1,9}");

    String authorization() {
        return request.getHeaders().get(HttpHeader.AUTHORIZATION);
    }

    int id() throws ApiException {
        var id = path.get("id");
        if (!ID.matcher(id).matches()) throw new ApiException(ApiException.Reason.NOT_FOUND);
        return Integer.parseInt(id);
    }

    int queryInt(String name, int fallback, int min, int max) throws ApiException {
        var text = query.getValue(name);
        if (text == null) return fallback;
        if (!DIGITS.matcher(text).matches()) throw new ApiException(ApiException.Reason.BAD_REQUEST);
        int value = Integer.parseInt(text);
        requireRange(value, min, max);
        return value;
    }

    <T> T body(Class<T> type) throws IOException, ApiException {
        try {
            T body = Json.MAPPER.readValue(Content.Source.asInputStream(request), type);
            if (body != null) return body;
        } catch (JacksonException e) {
            // The answer is the same as for null.
        }
        throw new ApiException(ApiException.Reason.BAD_REQUEST);
    }

    static void requireRange(long value, long min, long max) throws ApiException {
        if (value < min || value > max) throw new ApiException(ApiException.Reason.BAD_REQUEST);
    }
}
