// SPDX-License-Identifier: AGPL-3.0-only
//! Compile-time selector for the active Aethon wire descriptor table.
//! All descriptor files live inside the single `protocol` Zig module.
const options = @import("protocol_options");

pub const active = switch (options.client_version) {
    .cnbeta351 => @import("versions/cnbeta351_desc.zig"),
    .cnbeta353 => @import("versions/cnbeta353_desc.zig"),
};
