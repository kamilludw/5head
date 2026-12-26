/** What is wrong with an expression. */
final class CronException extends Exception {
    enum Kind { FIELD_COUNT, BAD_VALUE, OUT_OF_RANGE, REVERSED_RANGE, BAD_STEP }

    private static final long serialVersionUID = 1;

    private final Kind kind;
    private final int field;

    CronException(Kind kind, int field) {
        super(kind + " in field " + field);
        this.kind = kind;
        this.field = field;
    }

    Kind kind() {
        return kind;
    }

    int field() {
        return field;
    }
}
