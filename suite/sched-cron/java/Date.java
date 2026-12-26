record Date(int year, int month, int day) {
    private static final int EPOCH = 719_468;
    private static final int DAYS_PER_ERA = 146_097;

    /** The date of a day number, for days from 1970-01-01 on. Years start in March here, which puts the leap day last. */
    static Date of(int dayNumber) {
        int shifted = dayNumber + EPOCH;
        int era = shifted / DAYS_PER_ERA;
        int dayOfEra = shifted % DAYS_PER_ERA;
        int yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365;
        int dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100);
        int monthsSinceMarch = (5 * dayOfYear + 2) / 153;
        int month = monthsSinceMarch < 10 ? monthsSinceMarch + 3 : monthsSinceMarch - 9;
        return new Date(era * 400 + yearOfEra + (month <= 2 ? 1 : 0), month, dayOfYear - (153 * monthsSinceMarch + 2) / 5 + 1);
    }

    /** The inverse of {@link #of}. */
    int dayNumber() {
        int marchYear = month > 2 ? year : year - 1;
        int monthsSinceMarch = (month + 9) % 12;
        int leapDays = marchYear / 4 - marchYear / 100 + marchYear / 400;
        return 365 * marchYear + leapDays + (153 * monthsSinceMarch + 2) / 5 + day - 1 - EPOCH;
    }

    static int daysInMonth(int year, int month) {
        return switch (month) {
            case 2 -> year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) ? 29 : 28;
            case 4, 6, 9, 11 -> 30;
            default -> 31;
        };
    }
}
