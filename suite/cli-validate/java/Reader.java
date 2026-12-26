import java.time.LocalDate;
import java.time.format.DateTimeParseException;
import java.util.ArrayList;
import java.util.List;
import java.util.Optional;
import java.util.OptionalLong;
import java.util.Set;
import java.util.function.Predicate;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.node.MissingNode;

/** Reads values out of generic JSON. A value that is missing or wrong is reported and comes back empty. */
final class Reader {
    record Finding(String path, String message) {}

    final List<Finding> errors = new ArrayList<>();
    final List<Finding> warnings = new ArrayList<>();

    void error(String path, String message) {
        errors.add(new Finding(path, message));
    }

    void warn(String path, String message) {
        warnings.add(new Finding(path, message));
    }

    /** A missing node if {@code value} is not an object. */
    JsonNode object(JsonNode value, String path, List<String> properties) {
        if (!value.isObject()) {
            error(path, "must be an object");
            return MissingNode.getInstance();
        }
        for (var name : value.propertyNames()) {
            if (!properties.contains(name)) warn(path + "." + name, "is not a known property");
        }
        return value;
    }

    OptionalLong integer(JsonNode parent, String key, String parentPath, long min, long max) {
        var path = parentPath + "." + key;
        var value = parent.path(key);
        if (value.isMissingNode()) {
            error(path, "is missing");
            return OptionalLong.empty();
        }
        if (!value.isNumber() || value.doubleValue() != Math.rint(value.doubleValue())) {
            error(path, "must be a whole number");
            return OptionalLong.empty();
        }
        long number = (long) value.doubleValue();
        if (number < min || number > max) {
            error(path, "must be from " + min + " to " + max + ", not " + number);
            return OptionalLong.empty();
        }
        return OptionalLong.of(number);
    }

    Optional<String> text(JsonNode parent, String key, String parentPath) {
        var path = parentPath + "." + key;
        var value = parent.path(key);
        if (value.isMissingNode()) {
            error(path, "is missing");
            return Optional.empty();
        }
        if (!value.isString() || value.stringValue().isEmpty()) {
            error(path, "must be a text that is not empty");
            return Optional.empty();
        }
        return Optional.of(value.stringValue());
    }

    /** An id that is not in {@code taken} yet; it is added. */
    Optional<String> id(JsonNode parent, String path, Set<String> taken) {
        var id = text(parent, "id", path);
        if (id.isEmpty()) return id;
        if (!id.get().chars().allMatch(Reader::isIdChar)) {
            error(path + ".id", "may only have a-z, 0-9 and hyphens");
            return Optional.empty();
        }
        if (!taken.add(id.get())) error(path + ".id", "\"" + id.get() + "\" is taken");
        return id;
    }

    private static boolean isIdChar(int c) {
        return c >= 'a' && c <= 'z' || c >= '0' && c <= '9' || c == '-';
    }

    Optional<LocalDate> date(JsonNode parent, String key, String path) {
        return text(parent, key, path).flatMap(text -> {
            try {
                return Optional.of(LocalDate.parse(text));
            } catch (DateTimeParseException e) {
                error(path + "." + key, "\"" + text + "\" is not a date");
                return Optional.empty();
            }
        });
    }

    List<JsonNode> list(JsonNode parent, String key, String path) {
        var value = parent.path(key);
        if (value.isArray() && !value.isEmpty()) return List.copyOf(value.values());
        error(path + "." + key, value.isMissingNode() ? "is missing" : "must be a list that is not empty");
        return List.of();
    }

    /** The entries of a list that {@code isKnown} accepts, without repeats. */
    List<String> names(JsonNode parent, String key, String path, Predicate<String> isKnown) {
        var names = new ArrayList<String>();
        var list = list(parent, key, path);
        for (int i = 0; i < list.size(); i++) {
            var value = list.get(i);
            var at = path + "." + key + "[" + i + "]";
            if (!value.isString()) {
                error(at, "must be a text");
                continue;
            }
            var name = value.stringValue();
            if (!isKnown.test(name)) error(at, "\"" + name + "\" is unknown");
            else if (names.contains(name)) error(at, "\"" + name + "\" is there twice");
            else names.add(name);
        }
        return names;
    }
}
