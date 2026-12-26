import java.util.ArrayDeque;
import java.util.Deque;
import java.util.Locale;

final class XmlWriter {
    /**
     * @param cdata write URLs as CDATA
     * @param references write characters beyond ASCII as references
     */
    record Style(boolean cdata, boolean references) {}

    private final StringBuilder text = new StringBuilder("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n");
    private final Style style;
    private final Deque<String> open = new ArrayDeque<>();

    XmlWriter(Style style) {
        this.style = style;
    }

    @Override
    public String toString() {
        return text.toString();
    }

    void start(String name, Attribute... attributes) {
        writeTag(name, attributes);
        text.append('\n');
        open.push(name);
    }

    void end() {
        String name = open.pop();
        indent();
        writeEnd(name);
    }

    void element(String name, String content, Attribute... attributes) {
        writeTag(name, attributes);
        escape(content);
        writeEnd(name);
    }

    void url(String name, String url, Attribute... attributes) {
        if (!style.cdata()) {
            element(name, url, attributes);
            return;
        }
        writeTag(name, attributes);
        text.append("<![CDATA[").append(url).append("]]>");
        writeEnd(name);
    }

    /** A line of markup as it stands. */
    void raw(String markup) {
        indent();
        text.append(markup).append('\n');
    }

    private void indent() {
        text.repeat("  ", open.size());
    }

    private void writeTag(String name, Attribute[] attributes) {
        indent();
        text.append('<').append(name);
        for (var attribute : attributes) {
            text.append(' ').append(attribute.name()).append("=\"");
            escape(attribute.value());
            text.append('"');
        }
        text.append('>');
    }

    private void writeEnd(String name) {
        text.append("</").append(name).append(">\n");
    }

    /** Copies the runs between the characters it replaces. */
    private void escape(String content) {
        int from = 0;
        int next;
        for (int at = 0; at < content.length(); at = next) {
            int point = content.codePointAt(at);
            next = at + Character.charCount(point);
            String replacement = escapeOf(point);
            if (replacement == null) continue;
            text.append(content, from, at).append(replacement);
            from = next;
        }
        text.append(content, from, content.length());
    }

    private String escapeOf(int point) {
        return switch (point) {
            case '&' -> "&amp;";
            case '<' -> "&lt;";
            case '>' -> "&gt;";
            case '"' -> "&quot;";
            case '\'' -> "&apos;";
            default -> {
                if (point < 128 || !style.references()) yield null;
                yield point < 256 ? "&#" + point + ";" : "&#x" + Integer.toHexString(point).toUpperCase(Locale.ROOT) + ";";
            }
        };
    }
}
