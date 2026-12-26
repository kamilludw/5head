/** What the reader does not know yet. */
record Trace(long session, int shard, String origin) {
    void write(Writer w) {
        w.integer(16, session);
        w.fixed32(17, shard);
        w.text(18, origin);
    }
}
