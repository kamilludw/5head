package vm;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import vm.Expression.Binary;
import vm.Expression.Call;
import vm.Expression.Load;
import vm.Expression.Not;
import vm.Expression.Number;
import vm.Expression.Variable;
import vm.Statement.If;
import vm.Statement.Return;
import vm.Statement.Set;
import vm.Statement.Store;
import vm.Statement.While;

public final class Compiler {
    /** An operand that waits for the address of a function. */
    private record OpenCall(int at, String target) {}

    private int[] code = new int[256];
    private int size;
    private final Map<String, Integer> addresses = new HashMap<>();
    private final List<OpenCall> calls = new ArrayList<>();
    private final Map<String, Integer> slots = new HashMap<>();

    private Compiler() {}

    public static int[] compile(List<Function> program) {
        var compiler = new Compiler();
        program.forEach(compiler::addFunction);
        for (var call : compiler.calls) compiler.code[call.at] = compiler.addresses.get(call.target);
        return Arrays.copyOf(compiler.code, compiler.size);
    }

    private void addFunction(Function function) {
        addresses.put(function.name(), size);
        slots.clear();
        for (var parameter : function.parameters()) slots.put(parameter, slots.size());
        int variableCount = addWithGap(Op.ENTER);
        function.body().forEach(this::addStatement);
        add(Op.PUSH, 0, Op.RETURN);
        code[variableCount] = slots.size() - function.parameters().size();
    }

    private void addStatement(Statement statement) {
        switch (statement) {
            case Set(var name, var value) -> {
                addExpression(value);
                slots.putIfAbsent(name, slots.size());
                add(Op.SET, slots.get(name));
            }
            case Store(var index, var value) -> {
                addExpression(index);
                addExpression(value);
                add(Op.STORE);
            }
            case If(var condition, var then, var otherwise) -> {
                addExpression(condition);
                int toOtherwise = addWithGap(Op.JUMP_IF_ZERO);
                then.forEach(this::addStatement);
                if (otherwise.isEmpty()) {
                    land(toOtherwise);
                    return;
                }
                int toEnd = addWithGap(Op.JUMP);
                land(toOtherwise);
                otherwise.forEach(this::addStatement);
                land(toEnd);
            }
            case While(var condition, var body) -> {
                int start = size;
                addExpression(condition);
                int toEnd = addWithGap(Op.JUMP_IF_ZERO);
                body.forEach(this::addStatement);
                add(Op.JUMP, start);
                land(toEnd);
            }
            case Return(var value) -> {
                addExpression(value);
                add(Op.RETURN);
            }
        }
    }

    private void addExpression(Expression expression) {
        switch (expression) {
            case Number(var value) -> add(Op.PUSH, value);
            case Variable(var name) -> add(Op.GET, slots.get(name));
            case Load(var index) -> {
                addExpression(index);
                add(Op.LOAD);
            }
            case Not(var operand) -> {
                addExpression(operand);
                add(Op.NOT);
            }
            case Call(var target, var args) -> {
                args.forEach(this::addExpression);
                calls.add(new OpenCall(addWithGap(Op.CALL), target));
                add(args.size());
            }
            case Binary(var operation, var left, var right) -> {
                addExpression(left);
                addExpression(right);
                add(operation);
            }
        }
    }

    private void add(int... words) {
        if (size + words.length > code.length) code = Arrays.copyOf(code, 2 * code.length);
        for (int word : words) code[size++] = word;
    }

    /** Returns where the operand belongs that is not known yet. */
    private int addWithGap(int opcode) {
        add(opcode, 0);
        return size - 1;
    }

    private void land(int at) {
        code[at] = size;
    }
}
