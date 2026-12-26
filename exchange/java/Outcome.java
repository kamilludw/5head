import com.fasterxml.jackson.annotation.JsonValue;
import java.util.Locale;

enum Outcome {
    YES, NO;

    Outcome opposite() {
        return this == YES ? NO : YES;
    }

    /** As in JSON and in the database. */
    @JsonValue
    @Override
    public String toString() {
        return name().toLowerCase(Locale.ROOT);
    }
}
