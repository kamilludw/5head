package web;

/** An answer other than 200, with its body {@code {"error": code}}. */
public final class HttpError extends Exception {
    private static final long serialVersionUID = 1;

    private final int status;

    private HttpError(int status, String code) {
        super(code);
        this.status = status;
    }

    public static HttpError badRequest() {
        return new HttpError(400, "bad_request");
    }

    public static HttpError notFound() {
        return new HttpError(404, "not_found");
    }

    int status() {
        return status;
    }
}
