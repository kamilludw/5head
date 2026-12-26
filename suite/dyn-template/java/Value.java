import java.util.List;
import java.util.Map;

sealed interface Value {
    record Text(String content) implements Value {}

    record Int(long n) implements Value {}

    record Bool(boolean b) implements Value {}

    record Items(List<Value> items) implements Value {}

    record Members(Map<String, Value> members) implements Value {}

    static Value of(String text) {
        return new Text(text);
    }

    static Value of(long n) {
        return new Int(n);
    }

    static Value of(boolean b) {
        return new Bool(b);
    }

    default boolean isTrue() {
        return switch (this) {
            case Text(var content) -> !content.isEmpty();
            case Int(var n) -> n != 0;
            case Bool(var b) -> b;
            case Items(var items) -> !items.isEmpty();
            case Members _ -> true;
        };
    }

    default String text() {
        return switch (this) {
            case Text(var content) -> content;
            case Int(var n) -> Long.toString(n);
            case Bool(var b) -> Boolean.toString(b);
            case Items _, Members _ -> "";
        };
    }

    /** Null if there is none. */
    default Value member(String name) {
        return this instanceof Members(var members) ? members.get(name) : null;
    }
}
