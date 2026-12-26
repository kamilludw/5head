import java.util.ArrayList;
import java.util.List;

record Template(List<Node> nodes) {
    sealed interface Node {}

    record Text(String text) implements Node {}

    record Output(List<String> path, List<Filter> filters) implements Node {}

    record Each(List<String> path, List<Node> body) implements Node {}

    record If(List<String> path, List<Node> yes, List<Node> no) implements Node {}

    static Template parse(String source) {
        var block = new Parser(source).block();
        if (!block.end().isEmpty()) throw new IllegalArgumentException("unexpected {{" + block.end() + "}}");
        return new Template(block.nodes());
    }

    /** Later scopes are inner ones: they hide the names of earlier ones. */
    String render(List<Value> scopes) {
        var renderer = new Renderer(scopes);
        renderer.render(nodes);
        return renderer.html.toString();
    }

    /** @param end the {@code else} or closing tag that ended the block, or "" at the end of the source */
    private record Block(List<Node> nodes, String end) {}

    private static final class Parser {
        private final String source;
        private int position;

        Parser(String source) {
            this.source = source;
        }

        Block block() {
            var nodes = new ArrayList<Node>();
            while (true) {
                int open = source.indexOf("{{", position);
                String text = source.substring(position, open == -1 ? source.length() : open);
                if (!text.isEmpty()) nodes.add(new Text(text));
                if (open == -1) {
                    position = source.length();
                    return new Block(nodes, "");
                }
                int close = source.indexOf("}}", open);
                if (close == -1) throw new IllegalArgumentException("unclosed tag at " + open);
                position = close + 2;

                String tag = source.substring(open + 2, close).strip();
                if (tag.equals("else") || tag.startsWith("/")) return new Block(nodes, tag);
                if (tag.startsWith("#each ")) nodes.add(new Each(parsePath(tag.substring(6)), blockUntil("/each")));
                else if (tag.startsWith("#if ")) nodes.add(conditional(parsePath(tag.substring(4))));
                else nodes.add(parseOutput(tag));
            }
        }

        private List<Node> blockUntil(String closing) {
            var block = block();
            if (!block.end().equals(closing)) throw new IllegalArgumentException("expected {{" + closing + "}}, found {{" + block.end() + "}}");
            return block.nodes();
        }

        private Node conditional(List<String> path) {
            var yes = block();
            return switch (yes.end()) {
                case "/if" -> new If(path, yes.nodes(), List.of());
                case "else" -> new If(path, yes.nodes(), blockUntil("/if"));
                default -> throw new IllegalArgumentException("expected {{/if}}, found {{" + yes.end() + "}}");
            };
        }

        private static List<String> parsePath(String text) {
            var path = List.of(text.strip().split("\\.", -1));
            if (path.contains("") || path.getFirst().startsWith("#")) throw new IllegalArgumentException("bad path: " + text);
            return path;
        }

        private static Node parseOutput(String tag) {
            var parts = List.of(tag.split("\\|", -1));
            return new Output(parsePath(parts.getFirst()), parts.stream().skip(1).map(Filter::parse).toList());
        }
    }

    private static final class Renderer {
        private final StringBuilder html = new StringBuilder();
        private final ArrayList<Value> scopes;

        Renderer(List<Value> scopes) {
            this.scopes = new ArrayList<>(scopes);
        }

        void render(List<Node> nodes) {
            for (var node : nodes) render(node);
        }

        private void render(Node node) {
            switch (node) {
                case Text(var text) -> html.append(text);
                case Output(var path, var filters) -> {
                    var value = lookup(path);
                    if (value == null) return;
                    for (var filter : filters) value = filter.apply(value);
                    appendEscaped(value.text());
                }
                case Each(var path, var body) -> {
                    if (!(lookup(path) instanceof Value.Items(var items))) return;
                    for (var item : items) {
                        scopes.add(item);
                        render(body);
                        scopes.removeLast();
                    }
                }
                case If(var path, var yes, var no) -> {
                    var value = lookup(path);
                    render(value != null && value.isTrue() ? yes : no);
                }
            }
        }

        /** Null if there is no such value. */
        private Value lookup(List<String> path) {
            var value = resolve(path.getFirst());
            for (int i = 1; i < path.size() && value != null; i++) value = value.member(path.get(i));
            return value;
        }

        private Value resolve(String name) {
            if (name.equals("this")) return scopes.getLast();
            for (int i = scopes.size() - 1; i >= 0; i--) {
                var value = scopes.get(i).member(name);
                if (value != null) return value;
            }
            return null;
        }

        private void appendEscaped(String text) {
            int copied = 0;
            for (int i = 0; i < text.length(); i++) {
                String entity = switch (text.charAt(i)) {
                    case '&' -> "&amp;";
                    case '<' -> "&lt;";
                    case '>' -> "&gt;";
                    case '"' -> "&quot;";
                    case '\'' -> "&#39;";
                    default -> "";
                };
                if (entity.isEmpty()) continue;
                html.append(text, copied, i).append(entity);
                copied = i + 1;
            }
            html.append(text, copied, text.length());
        }
    }
}
