import java.util.Locale;

/** An answer that isn't a success. */
final class ApiException extends Exception {
    private static final long serialVersionUID = 1;

    enum Reason {
        BAD_REQUEST(400), UNAUTHORIZED(401), FORBIDDEN(403), NOT_FOUND(404), NAME_TAKEN(409), MARKET_CLOSED(409), ORDER_NOT_OPEN(409),
        INSUFFICIENT_FUNDS(422);

        final int status;

        Reason(int status) {
            this.status = status;
        }

        String code() {
            return name().toLowerCase(Locale.ROOT);
        }
    }

    final Reason reason;

    ApiException(Reason reason) {
        super(reason.code());
        this.reason = reason;
    }
}
