//! token.zig
//!
//! Conceptually: defines the atom types of the Lisp language — the smallest
//! meaningful units that source text is broken into.  A token carries its
//! syntactic category (TokenType) and the raw text slice it was read from.
//!
//! Why separate: both lexer.zig and parser.zig need to talk about tokens, but
//! neither should depend on the other.  Putting the shared types here breaks
//! that potential cycle and gives every module a single import for the type.
//!
//! Interactions: produced by lexer.zig, consumed by parser.zig.  The evaluator
//! and runtime never see tokens — they operate on the AST that parser builds.

const std = @import("std");

pub const TokenType = enum {
    lparen,    // (
    rparen,    // )
    number,    // 42, -3, 3.14
    symbol,    // foo, +, car, null?
    string,    // "hello world"
    true_lit,  // #t
    false_lit, // #f
    quote,     // '  (reader macro for quote)
    eof,       // sentinel: end of input
};

/// One lexical unit of source text.
/// `lexeme` is either a sub-slice of the original source (for fixed-text
/// tokens like parens) or a heap-allocated duplicate (for variable-length
/// tokens) so that tokens remain valid after the source buffer is gone.
pub const Token = struct {
    type: TokenType,
    lexeme: []const u8,
};
