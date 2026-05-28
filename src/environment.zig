//! environment.zig
//!
//! Conceptually: implements lexical scoping as a linked chain of hash-map
//! frames.  Each frame holds the bindings created in one scope (a lambda call,
//! a `let`, the global top-level).  Looking up a name walks the chain from the
//! innermost frame outward until a binding is found or the chain ends.
//!
//! Why separate: both the evaluator and main.zig need to create and query
//! scopes, but neither should own the data-structure details.  Isolating the
//! scoping rules here makes them easy to test and change in one place (e.g.
//! switching to persistent/immutable frames for better functional semantics).
//!
//! Interactions: imports ast.zig for the `Expr` value type; is imported by
//! evaluator.zig (creates child frames for lambda application and `define`)
//! and by main.zig (creates the global frame and calls registerBuiltins).

const std = @import("std");
const ast = @import("ast.zig");

pub const Environment = struct {
    bindings:  std.StringHashMap(ast.Expr),
    parent:    ?*Environment,
    allocator: std.mem.Allocator,

    /// Create an empty frame whose outer scope is `parent` (null for the top level).
    pub fn init(allocator: std.mem.Allocator, parent: ?*Environment) Environment {
        return .{
            .bindings  = std.StringHashMap(ast.Expr).init(allocator),
            .parent    = parent,
            .allocator = allocator,
        };
    }

    pub fn deinit(self: *Environment) void {
        self.bindings.deinit();
    }

    /// Bind `name` to `value` in *this* frame, creating or overwriting the
    /// binding.  Does not walk the parent chain — use `set` for mutation.
    pub fn define(self: *Environment, name: []const u8, value: ast.Expr) !void {
        try self.bindings.put(name, value);
    }

    /// Look up `name` walking outward through parent frames.
    /// Returns null when the name is unbound in every enclosing scope.
    pub fn get(self: *const Environment, name: []const u8) ?ast.Expr {
        if (self.bindings.get(name)) |v| return v;
        if (self.parent) |p| return p.get(name);
        return null;
    }

    /// Mutate an existing binding in the innermost frame that holds it.
    /// Returns true on success, false when the name is nowhere in scope.
    pub fn set(self: *Environment, name: []const u8, value: ast.Expr) bool {
        if (self.bindings.contains(name)) {
            self.bindings.put(name, value) catch return false;
            return true;
        }
        if (self.parent) |p| return p.set(name, value);
        return false;
    }
};
