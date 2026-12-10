# cryo-postgres

PostgreSQL databases from Cryo: a safe, typed layer over libpq, PostgreSQL's
own C client library.

- **Ownership does the cleanup.** A `Connection` closes when it is dropped, a
  result is freed, a prepared `Statement` is closed on the server, and a
  `Transaction` or `Savepoint` rolls back unless it was committed, so an
  early `return` or a `?` never leaves a handle open or a transaction half
  done.
- **Typed values both ways.** Parameters (`$1`, `$2`, ...) are sent from Cryo
  values through `ToSql` and columns read back through `FromSql`, with range
  and type checks: 300 read as a `u8` is an error, not a wrapped value.
- **The server's errors, whole.** Every fallible call returns
  `Result<T, PostgresError>`. A failure the server reports carries its
  SQLSTATE (named, as `SqlState::UNIQUE_VIOLATION`), message, detail, hint,
  and the table, column and constraint it concerns.
- **COPY and LISTEN/NOTIFY.** Bulk loading and unloading through `copy_in`
  and `copy_out`, and notifications with a timed wait.
- **The C interface is still there.** `Postgres::ffi` is the complete raw
  libpq binding, for anything this layer does not cover.

```cryo
import Postgres::{ Connection, PostgresError, Row };
import std::collections::str::{ Str };

function age_of(name: Str) -> Result<i32, PostgresError> {
    const db: Connection = Connection::connect("postgresql://app@localhost/app")?;
    db.execute_batch("create table if not exists people(name text primary key, age integer)")?;
    const age: i32 = 36;
    db.execute("insert into people(name, age) values ($1, $2) on conflict do nothing", [&name, &age])?;
    return db.query_row("select age from people where name = $1", [&name],
        (row: &Row) -> Result<i32, PostgresError> { return row.get::<i32>(0); });
}
```

## Adding it to a program

Name it in the program's cryoconfig, by the git repository it is published
in or by a `path` on this machine, with the versions accepted:

```ini
[dependencies]
cryo-postgres = { git = "https://github.com/jakelequire/cryo-postgres", version = "0.1" }
```

and import it by its namespace, `Postgres`:

```cryo
import Postgres::{ Connection, PostgresError, Row, Statement, Transaction };
```

### The libraries it links

libpq from PostgreSQL 18.7 and OpenSSL 3.5.9 (for TLS) are built into the
library: static archives for each platform ship in `native/`, so there is
nothing to install, not even on a machine without PostgreSQL.
`native/README.md` says how the archives are built.

| Platform | Archives |
| --- | --- |
| Windows, x86-64 (`x86_64-pc-windows-gnu`) | `native/windows/libpq.a`, `libssl.a`, `libcrypto.a` |
| Linux, x86-64 (`x86_64-pc-linux-gnu`) | `native/linux/libpq.a`, `libssl.a`, `libcrypto.a` |

The library needs Cryo 1.0.0 or later, on Windows or Linux (x86-64).
`Postgres::libpq_version()` says which libpq a program runs with, and
`db.server_version()` which server it is talking to.

## A tour

### Connecting

```cryo
const db: Connection = Connection::connect("host=localhost port=5432 dbname=app user=app")?;
const same: Connection = Connection::connect("postgresql://app:secret@localhost:5432/app?sslmode=require")?;
```

The connection string is libpq's, in either form, with every setting it
takes (`sslmode`, `connect_timeout`, `application_name`, ...); settings left
out come from libpq's environment variables (`PGHOST`, `PGPASSWORD`, ...).
The connection uses UTF-8. It closes when it is dropped; `db.close()` closes
it early. `is_open`, `transaction_status`, `backend_pid`,
`parameter_status`, `database`, `user`, `host`, `port` and `is_ssl` report
on it, and `reset` reconnects with the same settings.

Notices the server sends (warnings, `RAISE NOTICE`) go to the `postgres`
logger of `std::log`.

### Running SQL

| Call | Runs | Returns |
| --- | --- | --- |
| `db.execute_batch(sql)` | every statement in `sql`, no parameters | `()` |
| `db.execute(sql, params)` | one statement | rows affected |
| `db.query(sql, params)` | one statement | its `Rows` |
| `db.query_row(sql, params, read)` | one query, its first row through `read` | what `read` returns |
| `db.query_map(sql, params, read)` | one query, every row through `read` | an `Array` of what `read` returns |
| `db.prepare(sql)` | nothing yet: prepares one statement on the server | a `Statement` |

Parameters are a list of borrowed values, sent in order as `$1`, `$2`, ...:
`[&name, &age]`, or `[]` for none. Any type that implements `ToSql` can be
in it, and the list must have exactly as many entries as the statement has
parameters. A value is borrowed, so it is a named local or parameter: `&36`
and `&"Ada"` are not places, and the compiler refuses them.

A parameter is never spliced into the SQL, so there is nothing to escape.
For a name that must be (a table chosen at run time),
`db.escape_identifier(name)` and `db.escape_literal(text)` quote it as the
server does.

### Rows

```cryo
const minimum: i32 = 30;
const rows: Rows = db.query("select name, age from people where age > $1 order by name", [&minimum])?;
for (row in rows.iter()) {
    const name: String = row.get::<String>("name")?;
    const age: Option<i32> = row.get::<Option<i32>>(1)?;
}
```

A column is named by its position from 0 or by its name. `row.get::<T>(...)`
reads it as `T`; `row.get_ref(...)` gives it as a `ValueRef`, its type and
text, without converting it. `Rows` holds the whole result: `length`, `get`,
`first`, `column_names`, `column_type`, `rows_affected` and `command_tag`
describe it.

### Prepared statements

```cryo
const insert: Statement = db.prepare("insert into people(name, age) values ($1, $2)")?;
insert.execute([&name, &age])?;
```

The server decides a prepared statement's parameter types from its SQL, and
each value is sent as its parameter's type: an `i64` given for an `integer`
parameter is sent as an `integer` when it fits and refused
(`ParameterOutOfRange`) when it does not. `Statement` also has `query`,
`query_row`, `query_map`, `parameter_count`, `parameter_types`,
`column_count`, `column_names` and `column_type`. It is closed on the server
when it is dropped.

### Types

| Cryo type | Sent as | Read from |
| --- | --- | --- |
| `boolean` | `boolean` | `boolean` |
| `i8` `i16` `i32` `i64` `u8` `u16` `u32` | an integer type that holds it | any integer column, or a whole `numeric`, range-checked |
| `u64` | `bigint`, if at most `i64::MAX` | the same, if not negative |
| `f32` `f64` | `real`, `double precision` | a floating-point, integer or `numeric` column |
| `Str` `string` `String` | text, its type left to the server | any column but `bytea`, as its text (`String`) |
| `Array<u8>` | `bytea` | `bytea` |
| `Option<T>` | NULL for `None` | NULL as `None` |
| `Value` | its own kind | anything |

Text is sent the way a quoted literal is written, so a `Str` is accepted for
a `date`, a `uuid`, a `jsonb` or a `numeric` parameter, and any column but
`bytea` reads as its text. For a prepared statement, a number is converted
to the parameter's type where it fits (a `numeric` parameter takes an `i64`
or an `f64`).

A program's own type is sent and read by implementing the two traits:

```cryo
import Postgres::{ FromSql, FromSqlError, ParameterSlot, PostgresError, ToSql, ValueRef };

type struct Celsius { degrees: f64; }

implement trait ToSql for struct Celsius {
    bind_to(&this, slot: mut &ParameterSlot) -> Result<(), PostgresError> {
        return slot.bind_f64(this.degrees);
    }
}

implement trait FromSql for struct Celsius {
    static from_sql(value: ValueRef) -> Result<Celsius, FromSqlError> {
        return Result::Ok(Celsius { degrees: f64::from_sql(value)? });
    }
}
```

`ParameterSlot` also has `bind_text_as` and `bind_binary`, to send a value
as a type named by its `Type` (`Type::JSONB`, `Type::UUID`, ...).

### Transactions and savepoints

```cryo
function transfer(db: mut &Connection, from: i64, to: i64, amount: i64) -> Result<(), PostgresError> {
    const transaction: Transaction = db.transaction()?;
    (*transaction).execute("update accounts set balance = balance - $1 where id = $2", [&amount, &from])?;
    (*transaction).execute("update accounts set balance = balance + $1 where id = $2", [&amount, &to])?;
    return transaction.commit();
}
```

If either update fails, the `?` returns, the transaction is dropped, and
both updates are undone. A transaction reads as its connection, so
everything a `Connection` does is done through it; a call that takes a
parameter list is written on `(*transaction)`, as above. After a statement
fails inside a transaction, PostgreSQL refuses the rest until it is rolled
back, and `commit` reports `PostgresError::RolledBack`.

`transaction_with` takes `TransactionOptions`, built with
`isolation_level(IsolationLevel::Serializable)`, `read_only(true)` and
`deferrable(true)`. `savepoint()` on a connection, transaction or savepoint
opens a savepoint, which nests and rolls back the same way: a failure inside
one undoes only what it did, and the transaction goes on.

### Errors

```cryo
match (db.execute("insert into users(name) values ($1)", [&name])) {
    Result::Ok(_) => { }
    Result::Err(error) => {
        if (error.code() == Option::Some(SqlState::UNIQUE_VIOLATION)) {
            // the name is taken
        }
    }
}
```

`PostgresError::Database` is a failure the server reported, as a `DbError`
with its `severity`, `code`, `message`, `detail`, `hint`, `position`,
`schema`, `table`, `column`, `constraint` and more. `SqlState` names the
common codes and reads any other (`SqlState::from_code("23505")`), and
`class()` groups them. `is_transient()` says whether running the same
transaction again may succeed (a serialization failure or a deadlock). The
other variants are a connection that failed, and this library's own checks:
the wrong number of parameters, a parameter or column that does not exist, a
value that cannot be read as the type asked for (`ColumnConversion`), a
query that returned no row. Every variant prints a message with `{error}`.

### COPY

```cryo
mut writer: CopyIn = db.copy_in("copy people(name, age) from stdin (format csv)")?;
writer.write_str("Ada,36\n")?;
writer.write_str("Grace,45\n")?;
const loaded: u64 = writer.finish()?;

mut reader: CopyOut = db.copy_out("copy people to stdout (format csv)")?;
const everything: String = reader.read_all_text()?;
```

`CopyIn` takes data in pieces of any size (`write` for bytes), in whatever
format the `COPY` names; `finish` ends it and returns the rows loaded, and
`cancel`, or dropping it unfinished, makes the server discard it all.
`CopyOut` gives the data a row at a time (`read_row`) or whole. Either holds
the connection until it is done.

### LISTEN and NOTIFY

```cryo
db.listen("jobs")?;
other.notify("jobs", "42")?;
match (db.wait_for_notification(5000)?) {
    Option::Some(note) => { const job: Str = note.payload(); }
    Option::None => { }   // nothing within five seconds
}
```

`notifications()` returns those already received, without waiting.
`unlisten` and `unlisten_all` stop listening.

### Threads

A connection runs one statement at a time and is used by one thread at a
time; give each thread its own connection, or share one behind a lock.

## Developing

The tests need a PostgreSQL server they may create temporary tables on.
They connect with `CRYO_POSTGRES_TEST_URL`, a libpq connection string, which
is `host=localhost port=54329 user=postgres dbname=cryo_postgres_test` when
it is not set:

```
CRYO_POSTGRES_TEST_URL="host=localhost dbname=scratch user=me" cryo test
```

`native/README.md` says where `src/ffi.cryo` and the shipped archives come
from and how to update them to new releases.

## License

MIT; see `LICENSE`. The libpq and OpenSSL built into `native/` are under
their own licenses, in `native/LICENSE-PostgreSQL` (the PostgreSQL License)
and `native/LICENSE-OpenSSL` (Apache 2.0).
