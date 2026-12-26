void main(String[] args) {
    if (args.length == 0) {
        System.err.println("usage: cli-hello <name>");
        System.exit(1);
    }
    IO.println("hello " + args[0]);
}
