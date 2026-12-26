import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Formatter;
import java.util.List;
import java.util.Locale;

final class Search {
    private static final List<String> WORDS = List.of("battery", "error", "offline", "overheated", "reboot", "retry", "signature", "timeout");

    private final List<String> found = new ArrayList<>();
    /** One per word, as is {@code filesWith}. */
    private final int[] times = new int[WORDS.size()];
    private final int[] filesWith = new int[WORDS.size()];
    private int files;
    private int binary;

    void addFile(String path, byte[] content) {
        if (hasZero(content)) {
            binary++;
            return;
        }
        files++;
        var inFile = new int[WORDS.size()];
        var lines = new String(content, StandardCharsets.UTF_8).split("\n");
        for (int n = 0; n < lines.length; n++) {
            boolean isFound = false;
            for (int w = 0; w < inFile.length; w++) {
                int inLine = countWord(lines[n], WORDS.get(w));
                inFile[w] += inLine;
                isFound |= inLine > 0;
            }
            if (isFound) found.add(path + ":" + (n + 1) + ": " + lines[n]);
        }
        for (int w = 0; w < inFile.length; w++) {
            if (inFile[w] == 0) continue;
            times[w] += inFile[w];
            filesWith[w]++;
        }
    }

    String report() {
        var out = new StringBuilder();
        for (var line : found) out.append(line).append('\n');
        out.append('\n');
        var totals = new Formatter(out, Locale.US);
        for (int w = 0; w < times.length; w++) totals.format("%-10s %6d times in %d files\n", WORDS.get(w), times[w], filesWith[w]);
        totals.format("%d files searched, %d binary, %d lines found\n", files, binary, found.size());
        return out.toString();
    }

    private static boolean hasZero(byte[] content) {
        for (byte b : content) if (b == 0) return true;
        return false;
    }

    /** How often {@code word} stands alone in {@code line}. */
    private static int countWord(String line, String word) {
        int count = 0;
        for (int start = line.indexOf(word); start >= 0; ) {
            int end = start + word.length();
            if ((start == 0 || !isWordChar(line.charAt(start - 1))) && (end == line.length() || !isWordChar(line.charAt(end)))) count++;
            start = line.indexOf(word, end);
        }
        return count;
    }

    private static boolean isWordChar(char c) {
        return c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' || c == '_';
    }
}
