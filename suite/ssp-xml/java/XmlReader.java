import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Deque;
import java.util.List;

/** A pull parser. */
final class XmlReader {
    private sealed interface Token {}

    record Tag(String name, List<Attribute> attributes) implements Token {}

    private record Text(String content) implements Token {}

    private enum Mark implements Token { END, EOF }

    private final String text;
    private int position;
    /** The names of the open elements. */
    private final Deque<String> open = new ArrayDeque<>();
    /** The last tag closed itself: its end is still to come. */
    private boolean selfClosed;

    XmlReader(String text) {
        this.text = text;
    }

    XmlException fail(XmlException.Fault fault) {
        return new XmlException(fault, position);
    }

    /** The next child of the open element, which the caller must read to its end; null at the end of the open one. */
    Tag nextChild() throws XmlException {
        while (true) {
            switch (next()) {
                case Tag tag -> {
                    return tag;
                }
                case Text _ -> {}
                case Mark _ -> {
                    return null;
                }
            }
        }
    }

    /** The text of the open element, up to its end. */
    String readText() throws XmlException {
        String content = "";
        while (true) {
            switch (next()) {
                case Tag _ -> skip();
                case Text(String part) -> content += part;
                case Mark _ -> {
                    return content.strip();
                }
            }
        }
    }

    /** Passes over the rest of the open element. */
    void skip() throws XmlException {
        while (nextChild() != null) skip();
    }

    String attribute(Tag tag, String name) throws XmlException {
        for (var attribute : tag.attributes()) {
            if (attribute.name().equals(name)) return attribute.value();
        }
        throw fail(XmlException.Fault.VALUE);
    }

    private Token next() throws XmlException {
        if (selfClosed) {
            selfClosed = false;
            open.pop();
            return Mark.END;
        }
        while (position < text.length()) {
            if (text.charAt(position) != '<') return new Text(readCharacters());
            if (enclosed("<!--", "-->") != null || enclosed("<?", "?>") != null) continue;
            String cdata = enclosed("<![CDATA[", "]]>");
            if (cdata != null) return new Text(cdata);
            String closed = enclosed("</", ">");
            if (closed == null) return readTag();
            if (!closed.stripTrailing().equals(open.poll())) throw fail(XmlException.Fault.MISMATCH);
            return Mark.END;
        }
        if (!open.isEmpty()) throw fail(XmlException.Fault.UNTERMINATED);
        return Mark.EOF;
    }

    private String readCharacters() throws XmlException {
        int end = text.indexOf('<', position);
        String raw = text.substring(position, end < 0 ? text.length() : end);
        position += raw.length();
        return unescape(raw);
    }

    private Tag readTag() throws XmlException {
        position++;
        var tag = new Tag(readName(), new ArrayList<>());
        while (true) {
            while (position < text.length() && isSpace(text.charAt(position))) position++;
            if (accept(">")) break;
            if (accept("/>")) {
                selfClosed = true;
                break;
            }
            String name = readName();
            if (!accept("=")) throw fail(XmlException.Fault.SYNTAX);
            String value = enclosed("\"", "\"");
            if (value == null) value = enclosed("'", "'");
            if (value == null) throw fail(XmlException.Fault.SYNTAX);
            tag.attributes().add(new Attribute(name, unescape(value)));
        }
        open.push(tag.name());
        return tag;
    }

    private String readName() throws XmlException {
        int from = position;
        while (position < text.length() && isNameCharacter(text.charAt(position))) position++;
        if (position == from) throw fail(XmlException.Fault.SYNTAX);
        return text.substring(from, position);
    }

    private static boolean isSpace(char c) {
        return c == ' ' || c == '\n' || c == '\t' || c == '\r';
    }

    private static boolean isNameCharacter(char c) {
        return c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' || c == '-' || c == '.' || c == ':' || c == '_';
    }

    private boolean accept(String mark) {
        boolean isNext = text.startsWith(mark, position);
        if (isNext) position += mark.length();
        return isNext;
    }

    /** If {@code opening} is next, moves past the {@code closing} after it and returns what is between them; else null. */
    private String enclosed(String opening, String closing) throws XmlException {
        if (!accept(opening)) return null;
        int end = text.indexOf(closing, position);
        if (end < 0) throw fail(XmlException.Fault.UNTERMINATED);
        String inner = text.substring(position, end);
        position = end + closing.length();
        return inner;
    }

    private String unescape(String raw) throws XmlException {
        int at = raw.indexOf('&');
        if (at < 0) return raw;
        var unescaped = new StringBuilder(raw.length());
        int from = 0;
        while (at >= 0) {
            unescaped.append(raw, from, at);
            int end = raw.indexOf(';', at);
            if (end < 0) throw fail(XmlException.Fault.ENTITY);
            unescaped.appendCodePoint(codePointOf(raw.substring(at + 1, end)));
            from = end + 1;
            at = raw.indexOf('&', from);
        }
        return unescaped.append(raw, from, raw.length()).toString();
    }

    /** What an entity, the part between {@code &} and {@code ;}, stands for. */
    private int codePointOf(String entity) throws XmlException {
        return switch (entity) {
            case "amp" -> '&';
            case "lt" -> '<';
            case "gt" -> '>';
            case "quot" -> '"';
            case "apos" -> '\'';
            default -> {
                if (!entity.startsWith("#")) throw fail(XmlException.Fault.ENTITY);
                yield entity.startsWith("#x") ? parseCodePoint(entity.substring(2), 16) : parseCodePoint(entity.substring(1), 10);
            }
        };
    }

    private int parseCodePoint(String digits, int radix) throws XmlException {
        try {
            int point = Integer.parseUnsignedInt(digits, radix);
            if (point != 0 && Character.isValidCodePoint(point) && Character.getType(point) != Character.SURROGATE) return point;
        } catch (NumberFormatException _) {
            // Not a number: falls through to the fault.
        }
        throw fail(XmlException.Fault.ENTITY);
    }
}
