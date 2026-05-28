//! lexer.zig
//!
//! Conceptually: a single-pass character scanner that converts raw source
//! text into a flat, ordered list of tokens.  It understands Lisp lexical
//! conventions: parentheses, the quote shorthand, #t/#f boolean literals,
//! double-quoted strings, signed integers and decimals, symbols composed of
//! alphanumeric and punctuation characters, and semicolon line comments.
//!
//! Why separate: isolating tokenisation keeps parser.zig free of character-
//! level concerns and makes the lexer independently testable with only the
//! token.zig dependency.  Grammar changes (e.g. adding #| block comments |#)
//! only touch this file.
//!
//! Interactions: imports token.zig for Token / TokenType; called from main.zig
//! (REPL loop) and from parser.zig's convenience wrapper.  All lexeme strings
//! are either static literals ("(", ")") or heap-allocated duplicates of the
//! source region so callers can free the source buffer after tokenisation.

const std = @import("std");
const token = @import("token.zig");

pub const LexError = error{
    UnexpectedCharacter,
    UnterminatedString,
    InvalidBoolean,
    UnexpectedEof,
};

pub const Lexer = struct {
    source: []const u8,
    pos: usize,
    allocator: std.mem.Allocator,

    pub fn init(source: []const u8, allocator: std.mem.Allocator) Lexer {
        return .{ .source = source, .pos = 0, .allocator = allocator };
    }

    // ── private helpers ──────────────────────────────────────────────────────

    fn peek(self: *Lexer) ?u8 {
        if (self.pos >= self.source.len) return null;
        return self.source[self.pos];
    }

    fn peekAhead(self: *Lexer) ?u8 {
        if (self.pos + 1 >= self.source.len) return null;
        return self.source[self.pos + 1];
    }

    fn advance(self: *Lexer) void {
        self.pos += 1;
    }

    fn skipWhitespaceAndComments(self: *Lexer) void {
        while (self.peek()) |c| {
            if (c == ';') {
                // skip until end of line
                while (self.peek()) |ch| {
                    self.advance();
                    if (ch == '\n') break;
                }
            } else if (std.ascii.isWhitespace(c)) {
                self.advance();
            } else {
                break;
            }
        }
    }

    // ── token scanners ────────────────────────────────────────────────────────

    fn lexString(self: *Lexer) !token.Token {
        self.advance(); // consume opening "
        const start = self.pos;
        while (self.peek()) |c| {
            if (c == '\\') {
                self.advance();
                if (self.peek() == null) return LexError.UnterminatedString;
                self.advance();
            } else if (c == '"') {
                break;
            } else {
                self.advance();
            }
        }
        if (self.peek() == null) return LexError.UnterminatedString;
        const lex = try self.allocator.dupe(u8, self.source[start..self.pos]);
        self.advance(); // consume closing "
        return .{ .type = .string, .lexeme = lex };
    }

    fn lexBoolean(self: *Lexer) !token.Token {
        self.advance(); // consume #
        const c = self.peek() orelse return LexError.UnexpectedEof;
        self.advance();
        return switch (c) {
            't' => .{ .type = .true_lit,  .lexeme = "#t" },
            'f' => .{ .type = .false_lit, .lexeme = "#f" },
            else => LexError.InvalidBoolean,
        };
    }

    fn lexNumber(self: *Lexer) !token.Token {
        const start = self.pos;
        if (self.peek() == '-') self.advance();
        while (self.peek()) |c| { if (std.ascii.isDigit(c)) self.advance() else break; }
        if (self.peek() == '.') {
            self.advance();
            while (self.peek()) |c| { if (std.ascii.isDigit(c)) self.advance() else break; }
        }
        const lex = try self.allocator.dupe(u8, self.source[start..self.pos]);
        return .{ .type = .number, .lexeme = lex };
    }

    fn lexSymbol(self: *Lexer) !token.Token {
        const start = self.pos;
        while (self.peek()) |c| { if (isSymbolChar(c)) self.advance() else break; }
        const lex = try self.allocator.dupe(u8, self.source[start..self.pos]);
        return .{ .type = .symbol, .lexeme = lex };
    }

    // ── public API ────────────────────────────────────────────────────────────

    /// Consume the full source and return an owned slice of tokens ending with
    /// an `.eof` sentinel.  All variable-length lexemes are heap-allocated; the
    /// caller owns both the slice and the individual lexeme strings.
    pub fn tokenize(self: *Lexer) ![]token.Token {
        // In Zig 0.16, std.ArrayList is the unmanaged variant; allocator is
        // passed per-operation instead of being stored inside the list.
        var tokens: std.ArrayList(token.Token) = .empty;
        errdefer tokens.deinit(self.allocator);

        while (true) {
            self.skipWhitespaceAndComments();

            const c = self.peek() orelse {
                try tokens.append(self.allocator, .{ .type = .eof, .lexeme = "" });
                break;
            };

            switch (c) {
                '(' => { self.advance(); try tokens.append(self.allocator, .{ .type = .lparen, .lexeme = "(" }); },
                ')' => { self.advance(); try tokens.append(self.allocator, .{ .type = .rparen, .lexeme = ")" }); },
                '\'' => { self.advance(); try tokens.append(self.allocator, .{ .type = .quote,  .lexeme = "'" }); },
                '"'  => try tokens.append(self.allocator, try self.lexString()),
                '#'  => try tokens.append(self.allocator, try self.lexBoolean()),
                else => {
                    if (std.ascii.isDigit(c)) {
                        try tokens.append(self.allocator, try self.lexNumber());
                    } else if (c == '-' and self.peekAhead() != null and std.ascii.isDigit(self.peekAhead().?)) {
                        try tokens.append(self.allocator, try self.lexNumber());
                    } else if (isSymbolStart(c)) {
                        try tokens.append(self.allocator, try self.lexSymbol());
                    } else {
                        return LexError.UnexpectedCharacter;
                    }
                },
            }
        }

        return tokens.toOwnedSlice(self.allocator);
    }
};

// ── character classification helpers (file-level, no self) ───────────────────

fn isSymbolStart(c: u8) bool {
    return std.ascii.isAlphabetic(c) or switch (c) {
        '+', '-', '*', '/', '=', '<', '>', '!', '?', '_', ':', '%', '&', '|', '.' => true,
        else => false,
    };
}

fn isSymbolChar(c: u8) bool {
    return isSymbolStart(c) or std.ascii.isDigit(c);
}

// ── convenience wrapper ───────────────────────────────────────────────────────

/// Tokenise `source` and return an owned slice of tokens.
pub fn tokenize(source: []const u8, allocator: std.mem.Allocator) ![]token.Token {
    var lex = Lexer.init(source, allocator);
    return lex.tokenize();
}
