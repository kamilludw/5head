import java.util.ArrayList;
import java.util.Optional;

record Play(int id, int time, String screen, String campaign, int shownMs, boolean isOk, String signature) {
    static Batch<Play> parseBlock(String text, int block) {
        var lines = text.split("\n", -1);
        var plays = new ArrayList<Play>();
        for (int n = 0; n < lines.length; n++) parse(lines[n], block * Log.BLOCK_LINES + n).ifPresent(plays::add);
        return new Batch<>(plays, new Rejects(lines.length - plays.size(), 0, 0));
    }

    private static Optional<Play> parse(String line, int id) {
        var fields = line.split("\\|", -1);
        if (fields.length != 6) return Optional.empty();
        var status = fields[4];
        var signature = fields[5];
        if (!status.equals("ok") && !status.equals("failed") || signature.length() != 8) return Optional.empty();
        try {
            int time = Integer.parseUnsignedInt(fields[0]);
            int shownMs = Integer.parseUnsignedInt(fields[3]);
            return Optional.of(new Play(id, time, fields[1], fields[2], shownMs, status.equals("ok"), signature));
        } catch (NumberFormatException _) {
            return Optional.empty();
        }
    }
}
