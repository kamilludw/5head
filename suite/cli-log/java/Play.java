import java.util.Optional;

record Play(int hour, String screen, String campaign, long shownMs, int loadMs, Status status) {
    enum Status { OK, FAILED, SKIPPED }

    /** Empty if the line is damaged. */
    static Optional<Play> parse(String line) {
        var fields = line.split(" ", -1);
        if (fields.length != 6 || fields[0].length() != 24) return Optional.empty();
        var status = switch (fields[5]) {
            case "ok" -> Status.OK;
            case "failed" -> Status.FAILED;
            case "skipped" -> Status.SKIPPED;
            default -> null;
        };
        if (status == null) return Optional.empty();
        try {
            int hour = Integer.parseUnsignedInt(fields[0], 11, 13, 10);
            if (hour > 23) return Optional.empty();
            return Optional.of(new Play(hour, fields[1], fields[2], Integer.parseUnsignedInt(fields[3]), Integer.parseUnsignedInt(fields[4]), status));
        } catch (NumberFormatException e) {
            return Optional.empty();
        }
    }
}
