import java.util.Arrays;

/** A growable array of numbers. */
final class IntList {
    private int[] items;
    private int size;

    IntList() {
        this(new int[4], 0);
    }

    private IntList(int[] items, int size) {
        this.items = items;
        this.size = size;
    }

    int size() {
        return size;
    }

    int get(int at) {
        return items[at];
    }

    /** Returns the item replaced. */
    int set(int at, int item) {
        int old = items[at];
        items[at] = item;
        return old;
    }

    void add(int item) {
        insert(size, item);
    }

    void insert(int at, int item) {
        makeRoom(size + 1);
        System.arraycopy(items, at, items, at + 1, size - at);
        items[at] = item;
        size++;
    }

    void addAll(IntList other) {
        makeRoom(size + other.size);
        System.arraycopy(other.items, 0, items, size, other.size);
        size += other.size;
    }

    /** Returns the item removed. */
    int remove(int at) {
        int item = items[at];
        size--;
        System.arraycopy(items, at + 1, items, at, size - at);
        return item;
    }

    int removeLast() {
        return items[--size];
    }

    /** Takes the items from {@code at} on into a list of their own. */
    IntList splitOff(int at) {
        var tail = new IntList(Arrays.copyOfRange(items, at, size), size - at);
        size = at;
        return tail;
    }

    /** As {@link Arrays#binarySearch(int[], int)}. */
    int binarySearch(int item) {
        return Arrays.binarySearch(items, 0, size, item);
    }

    private void makeRoom(int needed) {
        if (needed > items.length) items = Arrays.copyOf(items, Math.max(needed, 2 * items.length));
    }
}
