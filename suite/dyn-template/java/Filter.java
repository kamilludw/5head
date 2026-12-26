import java.util.List;
import java.util.Locale;
import java.util.function.LongFunction;

interface Filter {
    List<String> WEEKDAYS = List.of("Thu", "Fri", "Sat", "Sun", "Mon", "Tue", "Wed");
    List<String> MONTHS = List.of("Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec");

    Value apply(Value value);

    static Filter parse(String text) {
        var parts = text.strip().split(":", 2);
        String argument = parts.length == 2 ? parts[1] : "";
        return switch (parts[0]) {
            case "upper" -> value -> Value.of(value.text().toUpperCase(Locale.ROOT));
            case "money" -> onInt(cents -> formatMoney(cents, argument));
            case "pad" -> {
                int width = Integer.parseInt(argument);
                yield value -> Value.of(padLeft(value.text(), width));
            }
            case "date" -> onInt(switch (argument) {
                case "day" -> Filter::formatDay;
                case "time" -> Filter::formatTime;
                case "iso" -> Filter::formatIso;
                default -> throw new IllegalArgumentException("bad filter: " + text);
            });
            default -> throw new IllegalArgumentException("bad filter: " + text);
        };
    }

    private static Filter onInt(LongFunction<String> format) {
        return value -> Value.of(value instanceof Value.Int(var n) ? format.apply(n) : "");
    }

    private static String padLeft(String text, int width) {
        return "0".repeat(Math.max(width - text.length(), 0)) + text;
    }

    private static String pad2(long n) {
        return padLeft(Long.toString(n), 2);
    }

    private static String formatMoney(long cents, String currency) {
        var money = new StringBuilder(cents < 0 ? "-" : "");
        money.append(switch (currency) {
            case "EUR" -> "€";
            case "GBP" -> "£";
            default -> currency + " ";
        });
        long amount = Math.abs(cents);
        String digits = Long.toString(amount / 100);
        for (int i = 0; i < digits.length(); i++) {
            if (i > 0 && (digits.length() - i) % 3 == 0) money.append(',');
            money.append(digits.charAt(i));
        }
        return money.append('.').append(pad2(amount % 100)).toString();
    }

    private static String formatTime(long epochSeconds) {
        long minutes = epochSeconds / 60;
        return pad2(minutes / 60 % 24) + ":" + pad2(minutes % 60);
    }

    private static String formatIso(long epochSeconds) {
        var date = CivilDate.of(epochSeconds / 86_400);
        return date.year() + "-" + pad2(date.month()) + "-" + pad2(date.day());
    }

    private static String formatDay(long epochSeconds) {
        long days = epochSeconds / 86_400;
        var date = CivilDate.of(days);
        return WEEKDAYS.get((int) (days % 7)) + " " + date.day() + " " + MONTHS.get((int) date.month() - 1);
    }

    record CivilDate(long year, long month, long day) {
        /** From days since 1970, counting years from 1 March so that the leap day comes last. */
        static CivilDate of(long days) {
            long z = days + 719_468;
            long era = z / 146_097;
            long dayOfEra = z % 146_097;
            long leapDays = dayOfEra / 1460 - dayOfEra / 36_524 + dayOfEra / 146_096;
            long yearOfEra = (dayOfEra - leapDays) / 365;
            long dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100);
            long m = (5 * dayOfYear + 2) / 153;
            long day = dayOfYear - (153 * m + 2) / 5 + 1;
            long year = era * 400 + yearOfEra;
            return m < 10 ? new CivilDate(year, m + 3, day) : new CivilDate(year + 1, m - 9, day);
        }
    }
}
