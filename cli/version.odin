// SPDX-License-Identifier: 0BSD
//
// Which release of rocinante this `roci` is. A download is built with `-define:ROCI_VERSION=<version>` by `dist`, so the number is the
// tag's and cannot drift; a `roci` built from the source says the version the repository is working towards (the `VERSION` file),
// with `dev` after it, since it is a commit between two releases.
package main

import "core:strings"

SOURCE_VERSION :: #load("../VERSION", string)
CONFIGURED_VERSION :: #config(ROCI_VERSION, "")

// The version as people read it: `v2026.1.0-alpha`.
version_text :: proc() -> string {
	if CONFIGURED_VERSION != "" {
		return v_prefixed(CONFIGURED_VERSION)
	}
	return strings.concatenate({v_prefixed(strings.trim_space(SOURCE_VERSION)), " dev"}, context.temp_allocator)
}

// `2026.1.0-alpha` is `v2026.1.0-alpha`; a word such as `dev` (the default of `dist`) stays as it is.
v_prefixed :: proc(version: string) -> string {
	if len(version) > 0 && version[0] >= '0' && version[0] <= '9' {
		return strings.concatenate({"v", version}, context.temp_allocator)
	}
	return version
}
