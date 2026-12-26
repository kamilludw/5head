/** What makes a document unreadable. */
final class XmlException extends Exception {
    enum Fault { UNTERMINATED, MISMATCH, ENTITY, SYNTAX, VALUE }

    private static final long serialVersionUID = 1;

    private final Fault fault;

    XmlException(Fault fault, int position) {
        super(fault + " at " + position);
        this.fault = fault;
    }

    Fault fault() {
        return fault;
    }
}
