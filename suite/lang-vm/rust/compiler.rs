use std::collections::HashMap;

use crate::language::*;

#[derive(Default)]
struct Compiler {
    code: Vec<i32>,
    addresses: HashMap<&'static str, i32>,
    /// Operands that wait for the address of a function.
    calls: Vec<(usize, &'static str)>,
    slots: HashMap<&'static str, i32>,
}

pub fn compile(program: &[FunctionNode]) -> Vec<i32> {
    let mut compiler = Compiler::default();
    for node in program {
        compiler.add_function(node);
    }
    for (at, target) in compiler.calls {
        compiler.code[at] = compiler.addresses[target];
    }
    compiler.code
}

impl Compiler {
    fn add_function(&mut self, node: &FunctionNode) {
        self.addresses.insert(node.name, self.code.len() as i32);
        self.slots = node.parameters.iter().copied().zip(0..).collect();
        self.code.extend([ENTER, 0]);
        let variable_count = self.code.len() - 1;
        self.add_statements(&node.body);
        self.code.extend([PUSH, 0, RETURN]);
        self.code[variable_count] = (self.slots.len() - node.parameters.len()) as i32;
    }

    fn add_statements(&mut self, statements: &[Statement]) {
        for statement in statements {
            self.add_statement(statement);
        }
    }

    fn add_statement(&mut self, statement: &Statement) {
        match statement {
            Statement::Set(name, value) => {
                self.add_expression(value);
                let next = self.slots.len() as i32;
                let slot = *self.slots.entry(name).or_insert(next);
                self.code.extend([SET, slot]);
            }
            Statement::Store { index, value } => {
                self.add_expression(index);
                self.add_expression(value);
                self.code.push(STORE);
            }
            Statement::If { condition, then, otherwise } => {
                self.add_expression(condition);
                let to_otherwise = self.add_jump(JUMP_IF_ZERO);
                self.add_statements(then);
                if otherwise.is_empty() {
                    self.land(to_otherwise);
                    return;
                }
                let to_end = self.add_jump(JUMP);
                self.land(to_otherwise);
                self.add_statements(otherwise);
                self.land(to_end);
            }
            Statement::While(condition, body) => {
                let start = self.code.len() as i32;
                self.add_expression(condition);
                let to_end = self.add_jump(JUMP_IF_ZERO);
                self.add_statements(body);
                self.code.extend([JUMP, start]);
                self.land(to_end);
            }
            Statement::Return(value) => {
                self.add_expression(value);
                self.code.push(RETURN);
            }
        }
    }

    fn add_expression(&mut self, expression: &Expression) {
        match expression {
            Expression::Number(value) => self.code.extend([PUSH, *value]),
            Expression::Variable(name) => self.code.extend([GET, self.slots[name]]),
            Expression::Load(index) => {
                self.add_expression(index);
                self.code.push(LOAD);
            }
            Expression::Not(operand) => {
                self.add_expression(operand);
                self.code.push(NOT);
            }
            Expression::Call(target, args) => {
                for arg in args {
                    self.add_expression(arg);
                }
                self.calls.push((self.code.len() + 1, target));
                self.code.extend([CALL, 0, args.len() as i32]);
            }
            Expression::Binary(operation, left, right) => {
                self.add_expression(left);
                self.add_expression(right);
                self.code.push(*operation);
            }
        }
    }

    /// Returns where the address belongs; `land` fills it in.
    fn add_jump(&mut self, opcode: i32) -> usize {
        self.code.extend([opcode, 0]);
        self.code.len() - 1
    }

    fn land(&mut self, at: usize) {
        self.code[at] = self.code.len() as i32;
    }
}
