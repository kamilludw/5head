package vm;

import java.util.List;

public record Function(String name, List<String> parameters, List<Statement> body) {}
