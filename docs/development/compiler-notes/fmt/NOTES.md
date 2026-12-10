# tigr_fmt notes

Exact G1 print text (type-system-g1 section 9.2). Sink is `&mut dyn core::fmt::Write`; no allocation,
no panics. Callers: `write_int(sink, i64)`, `write_float(sink, f64)`, `write_bool`, `write_none`,
`write_str`. Print joins values with a space and appends a newline itself (section 9.1).
Float digits come from core `{:e}`; layout and the even-digit tie rule are applied here.
