// SPDX-License-Identifier: AGPL-3.0-only
//! Selector for the active Aethon wire descriptor table.
//! All descriptor files live inside the single `protocol` Zig module.
pub const active = @import("versions/cnbeta353_desc.zig");
