# Changelog

## 0.1.0

The first release.

- `Connection`: connect with a libpq connection string (key-value or URI);
  `execute_batch`, `execute`, `query`, `query_row`, `query_map` and
  `prepare`; `escape_identifier` and `escape_literal`; `transaction_status`,
  `server_version`, `backend_pid`, `parameter_status`, `database`, `user`,
  `host`, `port`, `is_ssl`, `reset`; closed when dropped, or early with
  `close`. Server notices go to the `postgres` logger.
- `Statement`: prepared on the server, with the parameter types the server
  decided; `execute`, `query`, `query_row`, `query_map`; column names and
  types. Closed on the server when dropped.
- `Rows` and `Row`: a whole result, its rows by index or in order, columns
  by position or name, as any `FromSql` type or as a `ValueRef`; rows
  affected and the command tag.
- `ToSql` and `FromSql` for the integers, `f32`, `f64`, `boolean`, `String`,
  `Array<u8>` (as `bytea`), `Value` and `Option<T>`, and `ToSql` for `Str`
  and `string`, with range and type checks; a program's own types implement
  them through `ParameterSlot` and `ValueRef`. `Type` names PostgreSQL's
  built-in types.
- `Transaction` (with `TransactionOptions`: isolation level, read-only,
  deferrable) and nesting `Savepoint`, rolled back when dropped unless
  committed.
- `PostgresError`, with the server's fields as a `DbError` and its SQLSTATE
  as a `SqlState`.
- `CopyIn` and `CopyOut` for `COPY ... FROM STDIN` and `COPY ... TO STDOUT`.
- `listen`, `unlisten`, `notify`, `notifications` and
  `wait_for_notification`, giving `Notification`s.
- `Postgres::ffi`: the complete raw binding of libpq 18.7.
- libpq 18.7 and OpenSSL 3.5.9 ship built in, as static archives for Windows
  and for Linux (x86-64); nothing to install.
