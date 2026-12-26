final class DecodeException extends Exception {
    private static final long serialVersionUID = 1;

    enum Fault { TRUNCATED, VARINT, TAG, TEXT, DOUBLE }

    final Fault fault;

    DecodeException(Fault fault) {
        super("cannot decode: " + fault);
        this.fault = fault;
    }
}
