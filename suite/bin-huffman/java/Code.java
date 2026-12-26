/** A canonical code: the lengths are all that it takes to know the codes. */
final class Code {
    static final int SYMBOLS = 256;
    static final int MAX_BITS = 12;

    private Code() {}

    /** The number of bits for every symbol; 0 for one that does not occur. */
    static byte[] findLengths(int[] counts) {
        var weights = counts.clone();
        while (true) {
            var lengths = new byte[SYMBOLS];
            setDepths(buildTree(weights), 0, lengths);
            if (areShort(lengths)) return lengths;
            for (int symbol = 0; symbol < SYMBOLS; symbol++) weights[symbol] = (weights[symbol] + 1) / 2;
        }
    }

    private static boolean areShort(byte[] lengths) {
        for (byte length : lengths) if (length > MAX_BITS) return false;
        return true;
    }

    /** For at least one weight that is not 0. */
    private static Node buildTree(int[] weights) {
        var heap = new Heap();
        for (int symbol = 0; symbol < SYMBOLS; symbol++) {
            if (weights[symbol] > 0) heap.push(new Node.Leaf(weights[symbol], symbol));
        }
        for (int order = SYMBOLS; heap.size() > 1; order++) {
            var left = heap.pop();
            var right = heap.pop();
            heap.push(new Node.Inner(left.weight() + right.weight(), order, left, right));
        }
        return heap.pop();
    }

    private static void setDepths(Node node, int depth, byte[] depths) {
        switch (node) {
            case Node.Leaf leaf -> depths[leaf.symbol()] = (byte) Math.max(depth, 1);
            case Node.Inner inner -> {
                setDepths(inner.left(), depth + 1, depths);
                setDepths(inner.right(), depth + 1, depths);
            }
        }
    }

    /** They count up by length, then by symbol. */
    static int[] assign(byte[] lengths) {
        var codes = new int[SYMBOLS];
        int next = 0;
        for (int length = 1; length <= MAX_BITS; length++) {
            next <<= 1;
            for (int symbol = 0; symbol < SYMBOLS; symbol++) {
                if (lengths[symbol] == length) codes[symbol] = next++;
            }
        }
        return codes;
    }
}
