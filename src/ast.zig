//! ast.zig
//!
//! Conceptually: defines `Expr`, the single recursive tagged-union type that
//! serves simultaneously as the abstract syntax tree produced by the parser
//! *and* the value domain that the evaluator works in.  In Lisp, code is data,
//! so one type covers both roles — numbers, symbols, lists, lambdas, and
//! built-in procedures are all `Expr` values.
//!
//! Why separate: every other module (parser, evaluator, environment, builtins)
//! depends on this type.  Centralising it here means none of those modules
//! need to import each other just to share a value representation.
//!
//! Interactions: imported by parser.zig (constructs Expr nodes from tokens),
//! evaluator.zig (walks and reduces Expr trees), environment.zig (stores Expr
//! values in scope frames), and builtins.zig (receives / returns Expr).
//!
//! NOTE: Lambda.env is typed `*anyopaque` to break the cyclic dependency
//! between ast.zig and environment.zig.  Callers in evaluator.zig cast it back
//! to `*Environment` via `@ptrCast(@alignCast(...))`.

const std = @import("std");

/// Signature shared by all built-in procedures.
/// Arguments arrive already evaluated; `allocator` is provided for heap
/// allocations needed when constructing result values (e.g. `cons`, `list`).
pub const BuiltinFn = *const fn (args: []const Expr, allocator: std.mem.Allocator) anyerror!Expr;

/// A named built-in procedure (arithmetic, list ops, predicates, etc.).
pub const Builtin = struct {
    name: []const u8,
    func: BuiltinFn,
};

/// A user-defined closure: its parameter names, its single-body expression
/// (which may be a `begin` list for multi-form bodies), and a pointer to the
/// lexical environment that was active when the `lambda` form was evaluated.
pub const Lambda = struct {
    params: []const []const u8,
    body:   *const Expr,
    /// Actual dynamic type: *Environment.  Stored opaque to avoid a circular
    /// import between ast.zig and environment.zig.
    env: *anyopaque,
};

/// The universal Lisp value — doubles as an AST node.
pub const Expr = union(enum) {
    number:   f64,
    symbol:   []const u8,
    string:   []const u8,
    boolean:  bool,
    nil,                   // the empty list ()
    void_val,              // unspecified result (define, set!, display, newline)
    list:     []const Expr,
    lambda:   *const Lambda,
    builtin:  Builtin,

    /// Write a human-readable representation to a Zig 0.16 `*std.Io.Writer`.
    pub fn display(self: Expr, w: *std.Io.Writer) !void {
        switch (self) {
            .number => |n| {
                // Integers print without a decimal point for readability.
                if (n == @trunc(n) and n >= -9007199254740992.0 and n <= 9007199254740992.0) {
                    try w.print("{d}", .{@as(i64, @intFromFloat(n))});
                } else {
                    try w.print("{d}", .{n});
                }
            },
            .symbol   => |s| try w.writeAll(s),
            .string   => |s| try w.print("\"{s}\"", .{s}),
            .boolean  => |b| try w.writeAll(if (b) "#t" else "#f"),
            .nil      => try w.writeAll("()"),
            .void_val => try w.writeAll("#<void>"),
            .list => |items| {
                try w.writeByte('(');
                for (items, 0..) |item, i| {
                    if (i > 0) try w.writeByte(' ');
                    try item.display(w);
                }
                try w.writeByte(')');
            },
            .lambda  => try w.writeAll("#<lambda>"),
            .builtin => |b| try w.print("#<builtin:{s}>", .{b.name}),
        }
    }
};
