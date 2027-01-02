const std = @import("std");

test {
    _ = @import("utils_test.zig");
    _ = @import("scanner_test.zig");
    _ = @import("c_bindings_test.zig");
    _ = @import("oui_test.zig");
    _ = @import("ports_test.zig");
    _ = @import("resolver_test.zig");
    _ = @import("progress_test.zig");
    _ = @import("rtt_test.zig");
    _ = @import("connects_test.zig");
    _ = @import("live_test.zig");
    _ = @import("multicast_test.zig");
    _ = @import("kind_test.zig");
    _ = @import("default_route_test.zig");
    _ = @import("reach_test.zig");
    _ = @import("protocol_test.zig");
    _ = @import("neighbor_table_test.zig");
}
