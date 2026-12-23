pub const PUSH: i32 = 0;
pub const GET: i32 = 1;
pub const SET: i32 = 2;
pub const LOAD: i32 = 3;
pub const STORE: i32 = 4;
pub const ADD: i32 = 5;
pub const SUB: i32 = 6;
pub const MUL: i32 = 7;
pub const DIV: i32 = 8;
pub const REM: i32 = 9;
pub const AND: i32 = 10;
pub const OR: i32 = 11;
pub const XOR: i32 = 12;
pub const SHL: i32 = 13;
pub const SHR: i32 = 14;
pub const LESS: i32 = 15;
pub const EQUAL: i32 = 16;
pub const NOT: i32 = 17;
pub const JUMP: i32 = 18;
pub const JUMP_IF_ZERO: i32 = 19;
pub const CALL: i32 = 20;
pub const ENTER: i32 = 21;
pub const RETURN: i32 = 22;

pub enum Expression {
    Number(i32),
    Variable(&'static str),
    Load(Box<Expression>),
    Not(Box<Expression>),
    Call(&'static str, Vec<Expression>),
    /// The opcode is one from `ADD` to `EQUAL`.
    Binary(i32, Box<Expression>, Box<Expression>),
}

pub enum Statement {
    Set(&'static str, Expression),
    Store { index: Expression, value: Expression },
    If { condition: Expression, then: Vec<Statement>, otherwise: Vec<Statement> },
    While(Expression, Vec<Statement>),
    Return(Expression),
}

pub struct FunctionNode {
    pub name: &'static str,
    pub parameters: Vec<&'static str>,
    pub body: Vec<Statement>,
}

pub fn binary(operation: i32, left: Expression, right: Expression) -> Expression {
    Expression::Binary(operation, Box::new(left), Box::new(right))
}

pub fn less(left: Expression, right: Expression) -> Expression {
    binary(LESS, left, right)
}

pub fn add(name: &'static str, value: Expression) -> Statement {
    Statement::Set(name, binary(ADD, Expression::Variable(name), value))
}
