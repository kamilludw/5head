import java.util.ArrayList;
import java.util.List;
import java.util.Optional;
import java.util.function.Supplier;
import java.util.stream.Collectors;
import java.util.stream.IntStream;
import java.util.stream.Stream;
import lib.Bench;
import lib.Hash;
import lib.Pool;
import lib.Rng;
import lib.Screen;

static final int RULE_COUNT = 120;
static final long MAX_NUMBER = 1_000_000_000;
static final List<String> INVALID_TESTS = List.of("floor == \"GB\"", "country < 5", "venue == 5", "country * 2 > 5", "blocks(24)", "floor < 1000000001");

enum ErrorKind { UNEXPECTED_CHARACTER, UNTERMINATED_STRING, NUMBER_TOO_LARGE, UNEXPECTED_TOKEN, UNKNOWN_FIELD, UNKNOWN_CATEGORY, TYPE_MISMATCH }

static final class RuleException extends Exception {
    private static final long serialVersionUID = 1;

    final ErrorKind kind;
    final int at;

    RuleException(ErrorKind kind, int at) {
        super(kind + " at " + at);
        this.kind = kind;
        this.at = at;
    }
}

enum TextField {
    COUNTRY, CITY, VENUE;

    static Optional<TextField> parse(String word) {
        return Optional.ofNullable(switch (word) {
            case "country" -> COUNTRY;
            case "city" -> CITY;
            case "venue" -> VENUE;
            default -> null;
        });
    }

    String read(Screen screen) {
        return switch (this) {
            case COUNTRY -> screen.country();
            case CITY -> screen.city();
            case VENUE -> screen.venue();
        };
    }

    @Override
    public String toString() {
        return switch (this) {
            case COUNTRY -> "country";
            case CITY -> "city";
            case VENUE -> "venue";
        };
    }
}

enum Comparison {
    LESS("<"), AT_MOST("<="), GREATER(">"), AT_LEAST(">="), EQUAL("=="), NOT_EQUAL("!=");

    static final List<Comparison> ALL = List.of(values());

    private final String symbol;

    Comparison(String symbol) {
        this.symbol = symbol;
    }

    static Optional<Comparison> parse(String symbol) {
        return Optional.ofNullable(switch (symbol) {
            case "<" -> LESS;
            case "<=" -> AT_MOST;
            case ">" -> GREATER;
            case ">=" -> AT_LEAST;
            case "==" -> EQUAL;
            case "!=" -> NOT_EQUAL;
            default -> null;
        });
    }

    boolean holds(long a, long b) {
        return switch (this) {
            case LESS -> a < b;
            case AT_MOST -> a <= b;
            case GREATER -> a > b;
            case AT_LEAST -> a >= b;
            case EQUAL -> a == b;
            case NOT_EQUAL -> a != b;
        };
    }

    Comparison negated() {
        return switch (this) {
            case LESS -> AT_LEAST;
            case AT_MOST -> GREATER;
            case GREATER -> AT_MOST;
            case AT_LEAST -> LESS;
            case EQUAL -> NOT_EQUAL;
            case NOT_EQUAL -> EQUAL;
        };
    }

    Comparison mirrored() {
        return switch (this) {
            case LESS -> GREATER;
            case AT_MOST -> AT_LEAST;
            case GREATER -> LESS;
            case AT_LEAST -> AT_MOST;
            case EQUAL, NOT_EQUAL -> this;
        };
    }

    @Override
    public String toString() {
        return symbol;
    }
}

enum Operator {
    PLUS, MINUS, TIMES;

    long apply(long a, long b) {
        return switch (this) {
            case PLUS -> a + b;
            case MINUS -> a - b;
            case TIMES -> a * b;
        };
    }

    @Override
    public String toString() {
        return switch (this) {
            case PLUS -> "+";
            case MINUS -> "-";
            case TIMES -> "*";
        };
    }
}

/** A number computed from a screen. */
sealed interface Sum {
    long value(Screen screen);

    default Sum simplify() {
        return this;
    }
}

record Constant(long value) implements Sum {
    @Override
    public long value(Screen screen) {
        return value;
    }

    @Override
    public String toString() {
        return Long.toString(value);
    }
}

enum NumberField implements Sum {
    FLOOR, IMPRESSIONS, OPEN, CLOSE, WIDTH, HEIGHT;

    static Optional<NumberField> parse(String word) {
        return Optional.ofNullable(switch (word) {
            case "floor" -> FLOOR;
            case "impressions" -> IMPRESSIONS;
            case "open" -> OPEN;
            case "close" -> CLOSE;
            case "width" -> WIDTH;
            case "height" -> HEIGHT;
            default -> null;
        });
    }

    @Override
    public long value(Screen screen) {
        return switch (this) {
            case FLOOR -> screen.floorCents();
            case IMPRESSIONS -> screen.weeklyImpressions();
            case OPEN -> screen.openHour();
            case CLOSE -> screen.closeHour();
            case WIDTH -> screen.width();
            case HEIGHT -> screen.height();
        };
    }

    @Override
    public String toString() {
        return switch (this) {
            case FLOOR -> "floor";
            case IMPRESSIONS -> "impressions";
            case OPEN -> "open";
            case CLOSE -> "close";
            case WIDTH -> "width";
            case HEIGHT -> "height";
        };
    }
}

record Arithmetic(Operator op, Sum left, Sum right) implements Sum {
    @Override
    public long value(Screen screen) {
        return op.apply(left.value(screen), right.value(screen));
    }

    @Override
    public Sum simplify() {
        var simple = new Arithmetic(op, left.simplify(), right.simplify());
        return simple instanceof Arithmetic(_, Constant(long a), Constant(long b)) ? new Constant(op.apply(a, b)) : simple;
    }

    @Override
    public String toString() {
        return left + " " + op + " " + right;
    }
}

sealed interface Rule {
    boolean matches(Screen screen);

    default Rule simplify() {
        return this;
    }
}

record Always(boolean holds) implements Rule {
    @Override
    public boolean matches(Screen screen) {
        return holds;
    }

    @Override
    public String toString() {
        return Boolean.toString(holds);
    }
}

record AllOf(List<Rule> parts) implements Rule {
    @Override
    public boolean matches(Screen screen) {
        for (var part : parts) {
            if (!part.matches(screen)) return false;
        }
        return true;
    }

    @Override
    public Rule simplify() {
        return simplifyParts(parts, true);
    }

    @Override
    public String toString() {
        return parts.stream().map(part -> part instanceof AnyOf ? "(" + part + ")" : part.toString()).collect(Collectors.joining(" and "));
    }
}

record AnyOf(List<Rule> parts) implements Rule {
    @Override
    public boolean matches(Screen screen) {
        for (var part : parts) {
            if (part.matches(screen)) return true;
        }
        return false;
    }

    @Override
    public Rule simplify() {
        return simplifyParts(parts, false);
    }

    @Override
    public String toString() {
        return parts.stream().map(Rule::toString).collect(Collectors.joining(" or "));
    }
}

/** For an {@link AllOf} if {@code neutral} is true, else for an {@link AnyOf}. */
static Rule simplifyParts(List<Rule> parts, boolean neutral) {
    var kept = new ArrayList<Rule>();
    for (var part : parts) {
        switch (part.simplify()) {
            case AllOf(var nested) when neutral -> kept.addAll(nested);
            case AnyOf(var nested) when !neutral -> kept.addAll(nested);
            case Always constant -> {
                if (constant.holds() != neutral) return constant;
            }
            case Rule simple -> kept.add(simple);
        }
    }
    return switch (kept.size()) {
        case 0 -> new Always(neutral);
        case 1 -> kept.getFirst();
        default -> neutral ? new AllOf(kept) : new AnyOf(kept);
    };
}

record Not(Rule part) implements Rule {
    @Override
    public boolean matches(Screen screen) {
        return !part.matches(screen);
    }

    @Override
    public Rule simplify() {
        return switch (part.simplify()) {
            case Always(var holds) -> new Always(!holds);
            case Not(var inner) -> inner;
            case Compare(var op, var left, var right) -> new Compare(op.negated(), left, right);
            case Rule simple -> new Not(simple);
        };
    }

    @Override
    public String toString() {
        return part instanceof AllOf || part instanceof AnyOf ? "not (" + part + ")" : "not " + part;
    }
}

record Compare(Comparison op, Sum left, Sum right) implements Rule {
    @Override
    public boolean matches(Screen screen) {
        return op.holds(left.value(screen), right.value(screen));
    }

    @Override
    public Rule simplify() {
        return switch (new Compare(op, left.simplify(), right.simplify())) {
            case Compare(_, Constant(long a), Constant(long b)) -> new Always(op.holds(a, b));
            case Compare(_, Constant a, var b) -> new Compare(op.mirrored(), b, a);
            case Compare simple -> simple;
        };
    }

    @Override
    public String toString() {
        return left + " " + op + " " + right;
    }
}

record Between(Sum value, long low, long high) implements Rule {
    @Override
    public boolean matches(Screen screen) {
        return includes(value.value(screen));
    }

    @Override
    public Rule simplify() {
        if (low > high) return new Always(false);
        return switch (value.simplify()) {
            case Constant(long number) -> new Always(includes(number));
            case Sum simple -> new Between(simple, low, high);
        };
    }

    private boolean includes(long number) {
        return low <= number && number <= high;
    }

    @Override
    public String toString() {
        return "between(" + value + ", " + low + ", " + high + ")";
    }
}

record Is(TextField field, String value) implements Rule {
    @Override
    public boolean matches(Screen screen) {
        return field.read(screen).equals(value);
    }

    @Override
    public String toString() {
        return field + " == \"" + value + "\"";
    }
}

record OneOf(TextField field, List<String> values) implements Rule {
    @Override
    public boolean matches(Screen screen) {
        return values.contains(field.read(screen));
    }

    @Override
    public Rule simplify() {
        var distinct = values.stream().sorted().distinct().toList();
        return distinct.size() == 1 ? new Is(field, distinct.getFirst()) : new OneOf(field, distinct);
    }

    @Override
    public String toString() {
        return field + " in (\"" + String.join("\", \"", values) + "\")";
    }
}

record HasTag(String tag) implements Rule {
    @Override
    public boolean matches(Screen screen) {
        return screen.tags().contains(tag);
    }

    @Override
    public String toString() {
        return "tag has \"" + tag + "\"";
    }
}

record Blocks(int category) implements Rule {
    @Override
    public boolean matches(Screen screen) {
        return (screen.blockedCategories() >>> category & 1) == 1;
    }

    @Override
    public String toString() {
        return "blocks(" + category + ")";
    }
}

enum TokenKind { WORD, SYMBOL, QUOTED, DIGITS, END }

/**
 * @param text of a word, a symbol or a quoted string
 * @param value of digits
 */
record Token(TokenKind kind, String text, long value, int at) {
    Token(TokenKind kind, String text, int at) {
        this(kind, text, 0, at);
    }
}

static boolean isLetter(char c) {
    return c >= 'a' && c <= 'z';
}

static boolean isDigit(char c) {
    return c >= '0' && c <= '9';
}

/** Every token, and {@link TokenKind#END} at the end. */
static List<Token> lex(String text) throws RuleException {
    var tokens = new ArrayList<Token>();
    int at = 0;
    while (at < text.length()) {
        int start = at;
        char first = text.charAt(at++);
        switch (first) {
            case ' ' -> {}
            case '"' -> {
                int end = text.indexOf('"', at);
                if (end == -1) throw new RuleException(ErrorKind.UNTERMINATED_STRING, start);
                tokens.add(new Token(TokenKind.QUOTED, text.substring(at, end), start));
                at = end + 1;
            }
            case '<', '>', '=', '!' -> {
                if (at < text.length() && text.charAt(at) == '=') at++;
                String symbol = text.substring(start, at);
                if (Comparison.parse(symbol).isEmpty()) throw new RuleException(ErrorKind.UNEXPECTED_CHARACTER, start);
                tokens.add(new Token(TokenKind.SYMBOL, symbol, start));
            }
            case '(', ')', ',', '+', '-', '*' -> tokens.add(new Token(TokenKind.SYMBOL, text.substring(start, at), start));
            default -> {
                if (isLetter(first)) {
                    while (at < text.length() && isLetter(text.charAt(at))) at++;
                    tokens.add(new Token(TokenKind.WORD, text.substring(start, at), start));
                } else if (isDigit(first)) {
                    long value = first - '0';
                    for (; at < text.length() && isDigit(text.charAt(at)); at++) {
                        value = value * 10 + (text.charAt(at) - '0');
                        if (value > MAX_NUMBER) throw new RuleException(ErrorKind.NUMBER_TOO_LARGE, start);
                    }
                    tokens.add(new Token(TokenKind.DIGITS, "", value, start));
                } else {
                    throw new RuleException(ErrorKind.UNEXPECTED_CHARACTER, start);
                }
            }
        }
    }
    tokens.add(new Token(TokenKind.END, "", at));
    return tokens;
}

static final class Parser {
    private final List<Token> tokens;
    private int position;

    private Parser(List<Token> tokens) {
        this.tokens = tokens;
    }

    static Rule parse(String text) throws RuleException {
        var parser = new Parser(lex(text));
        var rule = parser.any();
        if (parser.peek().kind() != TokenKind.END) throw parser.error(ErrorKind.UNEXPECTED_TOKEN);
        return rule;
    }

    private Rule any() throws RuleException {
        var parts = new ArrayList<Rule>();
        do parts.add(all());
        while (accept("or"));
        return parts.size() == 1 ? parts.getFirst() : new AnyOf(parts);
    }

    private Rule all() throws RuleException {
        var parts = new ArrayList<Rule>();
        do parts.add(unary());
        while (accept("and"));
        return parts.size() == 1 ? parts.getFirst() : new AllOf(parts);
    }

    private Rule unary() throws RuleException {
        return accept("not") ? new Not(unary()) : test();
    }

    private Rule test() throws RuleException {
        if (accept("(")) {
            var rule = any();
            expect(")");
            return rule;
        }
        if (accept("true")) return new Always(true);
        if (accept("false")) return new Always(false);
        if (accept("between")) return between();
        if (accept("blocks")) return blocks();
        if (accept("tag")) {
            expect("has");
            return new HasTag(string());
        }
        if (peek().kind() == TokenKind.WORD) {
            var field = TextField.parse(peek().text());
            if (field.isPresent()) {
                position++;
                return textTest(field.get());
            }
        }
        var left = sum();
        var op = comparison();
        return new Compare(op, left, sum());
    }

    private Rule between() throws RuleException {
        expect("(");
        var value = sum();
        expect(",");
        long low = number();
        expect(",");
        long high = number();
        expect(")");
        return new Between(value, low, high);
    }

    private Rule blocks() throws RuleException {
        expect("(");
        var unknown = peek();
        long category = number();
        if (category < 0 || category >= Pool.CATEGORY_COUNT) throw new RuleException(ErrorKind.UNKNOWN_CATEGORY, unknown.at());
        expect(")");
        return new Blocks((int) category);
    }

    private Rule textTest(TextField field) throws RuleException {
        if (accept("==")) return new Is(field, string());
        if (accept("!=")) return new Not(new Is(field, string()));
        if (peek().kind() == TokenKind.SYMBOL && Comparison.parse(peek().text()).isPresent()) throw error(ErrorKind.TYPE_MISMATCH);
        boolean negated = accept("not");
        expect("in");
        expect("(");
        var values = new ArrayList<String>();
        do values.add(string());
        while (accept(","));
        expect(")");
        var rule = new OneOf(field, values);
        return negated ? new Not(rule) : rule;
    }

    private Sum sum() throws RuleException {
        var left = product();
        while (true) {
            if (accept("+")) left = new Arithmetic(Operator.PLUS, left, product());
            else if (accept("-")) left = new Arithmetic(Operator.MINUS, left, product());
            else return left;
        }
    }

    private Sum product() throws RuleException {
        var left = factor();
        while (accept("*")) left = new Arithmetic(Operator.TIMES, left, factor());
        return left;
    }

    private Sum factor() throws RuleException {
        var next = peek();
        if (next.kind() != TokenKind.WORD) return new Constant(number());
        if (TextField.parse(next.text()).isPresent()) throw error(ErrorKind.TYPE_MISMATCH);
        var field = NumberField.parse(next.text()).orElseThrow(() -> error(ErrorKind.UNKNOWN_FIELD));
        position++;
        return field;
    }

    private Comparison comparison() throws RuleException {
        if (peek().kind() != TokenKind.SYMBOL) throw error(ErrorKind.UNEXPECTED_TOKEN);
        var op = Comparison.parse(peek().text()).orElseThrow(() -> error(ErrorKind.UNEXPECTED_TOKEN));
        position++;
        return op;
    }

    private long number() throws RuleException {
        int sign = accept("-") ? -1 : 1;
        var next = peek();
        return switch (next.kind()) {
            case DIGITS -> {
                position++;
                yield sign * next.value();
            }
            case QUOTED -> throw error(ErrorKind.TYPE_MISMATCH);
            default -> throw error(ErrorKind.UNEXPECTED_TOKEN);
        };
    }

    private String string() throws RuleException {
        var next = peek();
        return switch (next.kind()) {
            case QUOTED -> {
                position++;
                yield next.text();
            }
            case DIGITS -> throw error(ErrorKind.TYPE_MISMATCH);
            default -> throw error(ErrorKind.UNEXPECTED_TOKEN);
        };
    }

    private Token peek() {
        return tokens.get(position);
    }

    /** Moves past the word or symbol if it is next. */
    private boolean accept(String text) {
        var next = peek();
        boolean isNext = (next.kind() == TokenKind.WORD || next.kind() == TokenKind.SYMBOL) && next.text().equals(text);
        if (isNext) position++;
        return isNext;
    }

    private void expect(String text) throws RuleException {
        if (!accept(text)) throw error(ErrorKind.UNEXPECTED_TOKEN);
    }

    /** An error at the next token. */
    private RuleException error(ErrorKind kind) {
        return new RuleException(kind, peek().at());
    }
}

static String drawFrom(List<String> list, Rng rng) {
    return "\"" + list.get(rng.below(list.size())) + "\"";
}

static String drawList(List<String> list, Rng rng) {
    return IntStream.range(0, 1 + rng.below(5)).mapToObj(_ -> drawFrom(list, rng)).collect(Collectors.joining(", "));
}

static String drawTest(Rng rng) {
    var op = Comparison.ALL.get(rng.below(6));
    return switch (rng.below(12)) {
        case 0 -> "country in (" + drawList(Pool.COUNTRIES, rng) + ")";
        case 1 -> "country not in (" + drawList(Pool.COUNTRIES, rng) + ")";
        case 2 -> "venue in (" + drawList(Pool.VENUES, rng) + ")";
        case 3 -> "venue " + (rng.below(2) == 0 ? "==" : "!=") + " " + drawFrom(Pool.VENUES, rng);
        case 4 -> "tag has " + drawFrom(Pool.TAGS, rng);
        case 5 -> "floor " + op + " " + (50 + rng.below(1950));
        case 6 -> rng.below(200_000) + " " + op + " impressions";
        case 7 -> {
            int low = rng.below(9);
            yield "between(open, " + low + ", " + (low - 1 + rng.below(6)) + ")";
        }
        case 8 -> "blocks(" + rng.below(24) + ")";
        case 9 -> "width * height " + op + " " + (1 + rng.below(8)) + " * 1000000";
        case 10 -> "close - open " + op + " " + (10 + rng.below(8)) + " + " + rng.below(5);
        default -> rng.below(2) == 0 ? "true" : rng.below(9) + " * 2 " + op + " " + rng.below(9) + " - " + rng.below(9);
    };
}

/** Parts go without brackets half of the time, which leaves their grouping to precedence. */
static String drawRule(Rng rng, int depth) {
    if (depth == 0 || rng.below(5) == 0) return drawTest(rng);
    Supplier<String> drawPart = () -> {
        String part = drawRule(rng, depth - 1);
        return rng.below(2) == 0 ? "(" + part + ")" : part;
    };
    int kind = rng.below(5);
    if (kind == 0) return "not " + drawPart.get();
    return Stream.generate(drawPart).limit(2 + rng.below(3)).collect(Collectors.joining(kind <= 2 ? " and " : " or "));
}

static String damage(Rng rng, String text) {
    int kind = rng.below(3);
    int at = rng.below(text.length());
    return switch (kind) {
        case 0 -> text.substring(0, at);
        case 1 -> text.substring(0, at) + "\"(),<$&x9".charAt(rng.below(9)) + text.substring(at);
        default -> text + " and " + INVALID_TESTS.get(rng.below(INVALID_TESTS.size()));
    };
}

static void hashRule(Hash hash, String text, List<Screen> pool) {
    Rule rule;
    try {
        rule = Parser.parse(text).simplify();
    } catch (RuleException error) {
        hash.add(error.kind.ordinal());
        hash.add(error.at);
        return;
    }
    int count = 0;
    int idSum = 0;
    for (var screen : pool) {
        if (!rule.matches(screen)) continue;
        count++;
        idSum += screen.id();
    }
    hash.addString(rule.toString());
    hash.add(count);
    hash.add(idSum);
}

void main(String[] args) {
    var pool = Pool.make(6_000, 6);

    Bench.run(args, i -> {
        var hash = new Hash();
        var rng = new Rng(i);
        for (int n = 0; n < RULE_COUNT; n++) {
            String text = drawRule(rng, 3);
            if (rng.below(8) == 0) text = damage(rng, text);
            hashRule(hash, text, pool);
        }
        return hash.value();
    });
}
