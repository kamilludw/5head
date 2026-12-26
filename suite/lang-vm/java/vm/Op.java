package vm;

/** The instructions, as they stand in the bytecode. */
final class Op {
    static final int PUSH = 0;
    static final int GET = 1;
    static final int SET = 2;
    static final int LOAD = 3;
    static final int STORE = 4;
    static final int ADD = 5;
    static final int SUB = 6;
    static final int MUL = 7;
    static final int DIV = 8;
    static final int REM = 9;
    static final int AND = 10;
    static final int OR = 11;
    static final int XOR = 12;
    static final int SHL = 13;
    static final int SHR = 14;
    static final int LESS = 15;
    static final int EQUAL = 16;
    static final int NOT = 17;
    static final int JUMP = 18;
    static final int JUMP_IF_ZERO = 19;
    static final int CALL = 20;
    static final int ENTER = 21;
    static final int RETURN = 22;

    private Op() {}
}
