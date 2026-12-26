import java.util.ArrayList;
import java.util.Arrays;
import java.util.Comparator;
import java.util.List;
import java.util.OptionalInt;
import java.util.Set;
import java.util.stream.Collectors;
import java.util.stream.IntStream;
import lib.Bench;
import lib.Hash;
import lib.Rng;

static final int MINUTES_PER_DAY = 1440;
static final int SUNDAY = 6;
static final int MARCH = 3;
static final int OCTOBER = 10;

static final int RULES = 300;
static final int ZONES_PER_RULE = 8;
static final int DAYS_BEFORE = 2;
static final int WHEEL_DAYS = 370;

// --- The calendar

/** Months are counted from January of year 0, so that intervals can be added to them. */
static int monthIndex(int year, int month) {
    return year * 12 + month - 1;
}

/** The day number of the first of the month. Years start in March here, which puts the leap day last. */
static int firstOfMonth(int index) {
    int shifted = index - 2;
    int year = shifted / 12;
    int monthsSinceMarch = shifted % 12;
    int daysBeforeMonth = (153 * monthsSinceMarch + 2) / 5;
    return 365 * year + year / 4 - year / 100 + year / 400 + daysBeforeMonth - 719_468;
}

/** The month that a day is in; the inverse of {@code firstOfMonth}. */
static int monthOf(int day) {
    int shifted = day + 719_468;
    int era = shifted / 146_097;
    int dayOfEra = shifted % 146_097;
    int yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365;
    int dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100);
    int monthsSinceMarch = (5 * dayOfYear + 2) / 153;
    return (era * 400 + yearOfEra) * 12 + monthsSinceMarch + 2;
}

/** 0 is Monday. */
static int weekdayOf(int day) {
    return (day + 3) % 7;
}

static int lastWeekdayOfMonth(int month, int weekday) {
    int last = firstOfMonth(month + 1) - 1;
    return last - (weekdayOf(last) - weekday + 7) % 7;
}

/** @param offset minutes ahead of UTC */
record Zone(int offset, boolean hasSummerTime) {
    static Zone draw(Rng rng) {
        return new Zone(30 * (rng.below(49) - 22), rng.below(3) != 0);
    }

    int toUtc(int localMinute) {
        int standard = localMinute - offset;
        return hasSummerTime && isSummerTime(standard - 60) ? standard - 60 : standard;
    }

    private static boolean isSummerTime(int minute) {
        int year = monthOf(minute / MINUTES_PER_DAY) / 12;
        return minute >= changeIn(year, MARCH) && minute < changeIn(year, OCTOBER);
    }

    /** 01:00 UTC on the last Sunday of the month. */
    private static int changeIn(int year, int month) {
        return lastWeekdayOfMonth(monthIndex(year, month), SUNDAY) * MINUTES_PER_DAY + 60;
    }
}

// --- Rules

/** Which day of a month a monthly pattern means. */
sealed interface MonthDay {
    /** Empty if the month has no such day. */
    OptionalInt in(int month);
}

record DayOfMonth(int day) implements MonthDay {
    public OptionalInt in(int month) {
        int found = firstOfMonth(month) + day - 1;
        return found < firstOfMonth(month + 1) ? OptionalInt.of(found) : OptionalInt.empty();
    }
}

record NthWeekday(int weekday, int nth) implements MonthDay {
    public OptionalInt in(int month) {
        int first = firstOfMonth(month);
        return OptionalInt.of(first + (weekday - weekdayOf(first) + 7) % 7 + 7 * (nth - 1));
    }
}

record LastWeekday(int weekday) implements MonthDay {
    public OptionalInt in(int month) {
        return OptionalInt.of(lastWeekdayOfMonth(month, weekday));
    }
}

sealed interface Pattern {
    /** The days from {@code first} to {@code last} on which the pattern falls, in order. */
    int[] matchingDays(int first, int last);

    static Pattern draw(Rng rng) {
        return switch (rng.below(4)) {
            case 0 -> new Daily(1 + rng.below(3));
            case 1 -> new Weekly(1 + rng.below(3), 1 + rng.below(127));
            case 2 -> new Monthly(1 + rng.below(2), new DayOfMonth(1 + rng.below(31)));
            default -> new Monthly(1 + rng.below(2), drawWeekday(rng));
        };
    }

    private static MonthDay drawWeekday(Rng rng) {
        int weekday = rng.below(7);
        int nth = rng.below(5);
        return nth == 0 ? new LastWeekday(weekday) : new NthWeekday(weekday, nth);
    }
}

record Daily(int interval) implements Pattern {
    public int[] matchingDays(int first, int last) {
        return IntStream.iterate(first, day -> day <= last, day -> day + interval).toArray();
    }
}

/** @param weekdays bit 0 is Monday */
record Weekly(int interval, int weekdays) implements Pattern {
    public int[] matchingDays(int first, int last) {
        return IntStream.iterate(first - weekdayOf(first), monday -> monday <= last, monday -> monday + 7 * interval)
                .flatMap(monday -> IntStream.range(0, 7).filter(weekday -> (weekdays >> weekday & 1) == 1).map(weekday -> monday + weekday))
                .filter(day -> day >= first && day <= last)
                .toArray();
    }
}

record Monthly(int interval, MonthDay monthDay) implements Pattern {
    public int[] matchingDays(int first, int last) {
        return IntStream.iterate(monthOf(first), month -> firstOfMonth(month) <= last, month -> month + interval)
                .flatMap(month -> monthDay.in(month).stream())
                .filter(day -> day >= first && day <= last)
                .toArray();
    }
}

sealed interface End {}

record Until(int day) implements End {}

record AfterCount(int count) implements End {}

/**
 * @param from local minutes from midnight
 * @param to above 1440 if the daypart ends the next day
 */
record Rule(Pattern pattern, int firstDay, End end, Set<Integer> excluded, int from, int to) {
    static Rule draw(Rng rng, int newYear) {
        var pattern = Pattern.draw(rng);
        int firstDay = newYear + rng.below(120);
        var end = rng.below(2) == 0 ? new Until(firstDay + rng.below(365)) : new AfterCount(1 + rng.below(200));
        var excluded = IntStream.range(0, rng.below(12)).mapToObj(_ -> firstDay + rng.below(200)).collect(Collectors.toSet());
        int from = 15 * rng.below(96);
        return new Rule(pattern, firstDay, end, excluded, from, from + 15 * (1 + rng.below(40)));
    }

    int[] occurrences(int lastDay) {
        var days = switch (end) {
            case Until(int day) -> Arrays.stream(pattern.matchingDays(firstDay, Math.min(day, lastDay)));
            case AfterCount(int count) -> Arrays.stream(pattern.matchingDays(firstDay, lastDay)).limit(count);
        };
        return days.filter(day -> !excluded.contains(day)).toArray();
    }
}

// --- The wheel

static final class Timer {
    static final int UNSCHEDULED = -1;

    final int id;
    private int due;
    private int bucket = UNSCHEDULED;
    private Timer previous;
    private Timer next;

    Timer(int id) {
        this.id = id;
    }
}

/** Minutes are counted from the wheel's start. */
static final class TimerWheel {
    static final int LEVEL_BITS = 6;
    static final int LEVEL_SIZE = 1 << LEVEL_BITS;
    static final int LEVELS = 4;
    static final Comparator<Timer> BY_ID = Comparator.comparingInt(timer -> timer.id);

    /** First timer of each bucket, level by level. */
    private final Timer[] heads = new Timer[LEVELS * LEVEL_SIZE];
    private int now;

    int now() {
        return now;
    }

    /** The timer must not be scheduled yet. One that is overdue fires in the next minute. */
    void schedule(Timer timer, int due) {
        timer.due = Math.max(due, now + 1);
        link(timer);
    }

    /** The timer must be scheduled. */
    void unschedule(Timer timer) {
        if (timer.previous == null) heads[timer.bucket] = timer.next;
        else timer.previous.next = timer.next;
        if (timer.next != null) timer.next.previous = timer.previous;
        timer.bucket = Timer.UNSCHEDULED;
    }

    /** Moves on by a minute and returns the timers that are due, in order. Call {@code take} before firing each. */
    List<Timer> tick() {
        now++;
        for (int level = 1; level < LEVELS && now % (1 << (level * LEVEL_BITS)) == 0; level++) cascade(level);
        var due = timersIn(now % LEVEL_SIZE);
        due.sort(BY_ID);
        return due;
    }

    /** Unschedules a due timer; false if firing an earlier one has already cancelled or postponed it. */
    boolean take(Timer timer) {
        if (timer.bucket != now % LEVEL_SIZE) return false;
        unschedule(timer);
        return true;
    }

    /** Spreads the current bucket of a level over the levels below. */
    private void cascade(int level) {
        int bucket = bucketOf(level, now);
        var timers = timersIn(bucket);
        heads[bucket] = null;
        for (var timer : timers) link(timer);
    }

    private List<Timer> timersIn(int bucket) {
        var timers = new ArrayList<Timer>();
        for (var timer = heads[bucket]; timer != null; timer = timer.next) timers.add(timer);
        return timers;
    }

    private void link(Timer timer) {
        int wait = timer.due - now;
        int level = 0;
        while (wait >= 1 << ((level + 1) * LEVEL_BITS)) level++;
        timer.bucket = bucketOf(level, timer.due);
        timer.previous = null;
        timer.next = heads[timer.bucket];
        if (timer.next != null) timer.next.previous = timer;
        heads[timer.bucket] = timer;
    }

    private static int bucketOf(int level, int minute) {
        return level * LEVEL_SIZE + (minute >> (level * LEVEL_BITS)) % LEVEL_SIZE;
    }
}

// --- Playing

enum State { WAITING, LIVE, ENDED, CANCELLED }

static final class Play {
    final int rule;
    final Timer timer;
    State state = State.WAITING;
    int start;
    int end;

    Play(int id, int rule, int start, int end) {
        timer = new Timer(id);
        this.rule = rule;
        this.start = start;
        this.end = end;
    }
}

/** Every occurrence of random rules, in minutes from {@code DAYS_BEFORE} days before the year. The id of a play is its position. */
static List<Play> planPlays(Rng rng, int year) {
    int newYear = firstOfMonth(monthIndex(year, 1));
    int lastDay = firstOfMonth(monthIndex(year + 1, 1)) - 1;
    int epoch = (newYear - DAYS_BEFORE) * MINUTES_PER_DAY;
    var plays = new ArrayList<Play>();
    for (int id = 0; id < RULES; id++) {
        var rule = Rule.draw(rng, newYear);
        var days = rule.occurrences(lastDay);
        for (int n = 0; n < ZONES_PER_RULE; n++) {
            var zone = Zone.draw(rng);
            for (int day : days) {
                int midnight = day * MINUTES_PER_DAY;
                plays.add(new Play(plays.size(), id, zone.toUtc(midnight + rule.from()) - epoch, zone.toUtc(midnight + rule.to()) - epoch));
            }
        }
    }
    return plays;
}

/** Starts and ends plays as their timers fire. */
static final class Playout {
    final TimerWheel wheel = new TimerWheel();
    final int[] live = new int[RULES];
    int cancelled;
    int postponed;

    Playout(List<Play> plays) {
        for (var play : plays) wheel.schedule(play.timer, play.start);
    }

    /** Starts or ends the play; true if it started. */
    boolean fire(Play play) {
        if (play.state == State.LIVE) {
            play.state = State.ENDED;
            live[play.rule]--;
            return false;
        }
        play.state = State.LIVE;
        live[play.rule]++;
        wheel.schedule(play.timer, play.end);
        return true;
    }

    void cancel(Play play) {
        if (play.state == State.ENDED || play.state == State.CANCELLED) return;
        if (play.state == State.LIVE) live[play.rule]--;
        play.state = State.CANCELLED;
        wheel.unschedule(play.timer);
        cancelled++;
    }

    void postpone(Play play, int minutes) {
        if (play.state != State.WAITING) return;
        play.start += minutes;
        play.end += minutes;
        wheel.unschedule(play.timer);
        wheel.schedule(play.timer, play.start);
        postponed++;
    }
}

void main(String[] args) {
    Bench.run(args, i -> {
        var hash = new Hash();
        var rng = new Rng(i);
        int year = 2026 + rng.below(4);
        var plays = planPlays(rng, year);
        var playout = new Playout(plays);
        for (int minute = 0; minute < WHEEL_DAYS * MINUTES_PER_DAY; minute++) {
            for (var timer : playout.wheel.tick()) {
                if (!playout.wheel.take(timer)) continue;
                var play = plays.get(timer.id);
                boolean started = playout.fire(play);
                hash.add(playout.wheel.now());
                hash.add(timer.id);
                hash.add(playout.live[play.rule]);
                if (!started) continue;
                switch (rng.below(16)) {
                    case 0 -> playout.cancel(plays.get(rng.below(plays.size())));
                    case 1 -> playout.postpone(plays.get(rng.below(plays.size())), 1 + rng.below(4320));
                    default -> {}
                }
            }
        }
        hash.add(plays.size());
        hash.add(playout.cancelled);
        hash.add(playout.postponed);
        return hash.value();
    });
}
