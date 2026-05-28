//! parser.zig
//!
//! Conceptually: a recursive-descent parser that consumes the flat token
//! stream from the lexer and produces a list of Expr trees.  Lisp's uniform
//! parenthesised s-expression syntax makes the grammar trivially small: every
//! `(…)` becomes an Expr.list node; atoms become their matching Expr variant;
//! the quote shorthand `'x` is desugared to `(quote x)` here.
//!
//! Why separate: the parser understands token structure; the evaluator
//! understands evaluation order.  Keeping them apart means grammar changes
//! (new reader syntax, datum labels, etc.) never touch evaluation logic.
//!
//! Interactions: imports token.zig (Token / TokenType) and ast.zig (Expr);
//! called from main.zig after lexer.zig has produced the token slice.

const std = @import("std");
const token_mod = @import("token.zig");
const ast       = @import("ast.zig");

pub const ParseError = error{
    UnexpectedEof,
    UnexpectedRparen,
    InvalidNumber,
};

pub const Parser = struct {
    tokens:    []const token_mod.Token,
    pos:       usize,
    allocator: std.mem.Allocator,

    pub fn init(tokens: []const token_mod.Token, allocator: std.mem.Allocator) Parser {
        return .{ .tokens = tokens, .pos = 0, .allocator = allocator };
    }

    fn peek(self: *const Parser) token_mod.Token {
        return self.tokens[self.pos];
    }

    fn advance(self: *Parser) token_mod.Token {
        const t = self.tokens[self.pos];
        if (self.pos + 1 < self.tokens.len) self.pos += 1;
        return t;
    }

    /// Parse all top-level expressions until the EOF token.
    pub fn parseAll(self: *Parser) anyerror![]ast.Expr {
        var exprs: std.ArrayList(ast.Expr) = .empty;
        while (self.peek().type != .eof) {
            try exprs.append(self.allocator, try self.parseExpr());
        }
        return exprs.toOwnedSlice(self.allocator);
    }

    pub fn parseExpr(self: *Parser) anyerror!ast.Expr {
        const t = self.peek();
        switch (t.type) {
            .eof    => return ParseError.UnexpectedEof,
            .rparen => return ParseError.UnexpectedRparen,

            .lparen => {
                _ = self.advance();
                return self.parseList();
            },

            .quote => {
                _ = self.advance();
                const inner = try self.parseExpr();
                // Desugar 'x → (quote x)
                const lst = try self.allocator.alloc(ast.Expr, 2);
                lst[0] = .{ .symbol = "quote" };
                lst[1] = inner;
                return ast.Expr{ .list = lst };
            },

            .number => {
                _ = self.advance();
                const n = std.fmt.parseFloat(f64, t.lexeme) catch
                    return ParseError.InvalidNumber;
                return ast.Expr{ .number = n };
            },

            .symbol => {
                _ = self.advance();
                return ast.Expr{ .symbol = t.lexeme };
            },

            .string => {
                _ = self.advance();
                return ast.Expr{ .string = t.lexeme };
            },

            .true_lit => {
                _ = self.advance();
                return ast.Expr{ .boolean = true };
            },

            .false_lit => {
                _ = self.advance();
                return ast.Expr{ .boolean = false };
            },
        }
    }

    fn parseList(self: *Parser) anyerror!ast.Expr {
        var items: std.ArrayList(ast.Expr) = .empty;
        while (true) {
            if (self.peek().type == .eof)    return ParseError.UnexpectedEof;
            if (self.peek().type == .rparen) { _ = self.advance(); break; }
            try items.append(self.allocator, try self.parseExpr());
        }
        const slice = try items.toOwnedSlice(self.allocator);
        // () — the empty list — is represented as nil
        if (slice.len == 0) return .nil;
        return ast.Expr{ .list = slice };
    }
};

/// Parse a token slice and return an owned slice of top-level Expr nodes.
pub fn parse(tokens: []const token_mod.Token, allocator: std.mem.Allocator) anyerror![]ast.Expr {
    var p = Parser.init(tokens, allocator);
    return p.parseAll();
}
