import java.util.Locale;
import java.util.StringJoiner;
import lib.Bench;
import lib.Hash;
import lib.Rng;

static final int EXPRESSIONS = 6_000;
static final int INSTANTS = 6;
static final int FIRES = 5;
static final int LAST_INSTANT = 60_000_000;
static final String DAMAGE = "?x-/,*9 ";

void main(String[] args) {
    Bench.run(args, i -> {
        var hash = new Hash();
        var rng = new Rng(i);
        for (int n = 0; n < EXPRESSIONS; n++) {
            String expression = drawExpression(rng);
            try {
                hashFires(hash, rng, Schedule.parse(expression));
            } catch (CronException e) {
                hash.add(e.kind().ordinal());
                hash.add(e.field());
            }
        }
        return hash.value();
    });
}

static void hashFires(Hash hash, Rng rng, Schedule schedule) {
    for (int n = 0; n < INSTANTS; n++) {
        int minute = rng.below(LAST_INSTANT);
        for (int fire = 0; fire < FIRES; fire++) {
            var next = schedule.nextFire(minute);
            hash.add(next.orElse(0));
            if (next.isEmpty()) break;
            minute = next.getAsInt();
        }
    }
}

static String drawExpression(Rng rng) {
    var fields = new StringJoiner(" ");
    for (var field : Field.values()) fields.add(drawField(rng, field));
    String text = fields.toString();
    if (rng.below(4) == 0) text = text.toLowerCase(Locale.ROOT);
    if (rng.below(12) > 0) return text;
    int at = rng.below(text.length());
    return text.substring(0, at) + DAMAGE.charAt(rng.below(DAMAGE.length())) + text.substring(at + 1);
}

static String drawField(Rng rng, Field field) {
    int kind = rng.below(8);
    boolean named = rng.below(2) == 0;
    return switch (kind) {
        case 0, 1, 2 -> "*";
        case 3 -> "*/" + (2 + rng.below(14));
        case 4 -> field.write(drawValue(rng, field), named) + "/" + (2 + rng.below(6));
        default -> {
            var items = new StringJoiner(",");
            for (int n = 1 + rng.below(3); n > 0; n--) items.add(drawItem(rng, field, named));
            yield items.toString();
        }
    };
}

static int drawValue(Rng rng, Field field) {
    return field.min + rng.below(field.max - field.min + 1);
}

static String drawItem(Rng rng, Field field, boolean named) {
    int shape = rng.below(4);
    int a = drawValue(rng, field);
    if (shape < 2) return field.write(a, named);
    int b = drawValue(rng, field);
    String range = field.write(Math.min(a, b), named) + "-" + field.write(Math.max(a, b), named);
    return shape == 2 ? range : range + "/" + (2 + rng.below(6));
}
