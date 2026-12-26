sealed interface Node {
    int weight();

    int order();

    record Leaf(int weight, int symbol) implements Node {
        @Override
        public int order() {
            return symbol;
        }
    }

    record Inner(int weight, int order, Node left, Node right) implements Node {}

    default boolean isBefore(Node other) {
        return weight() < other.weight() || weight() == other.weight() && order() < other.order();
    }
}
