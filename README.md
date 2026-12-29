# PostgreSQL for Espuki

This is a PostgreSQL client for Espuki. It's written completely in Espuki, and you don't need `libpq` or anything else.

You can use it with PostgreSQL 10 or later. We have tested it with 17.12 and 18.7.

## Getting started

Add the library to your project:

```sh
espuki library add <folder> postgresql https://github.com/NotSpooky/Espuki-PostgreSQL.git <commit>
```

Here is an example with a query. The rows are converted to your own struct:

```text
import "postgresql:postgresql.espuki".

Struct [$id Integer, $fullName U8String, $score Float64?] → Player.

core {players from Integer $lowest} Statement {
  statement "select id, full_name, score from players where id >= $lowest order by id" with [$lowest lowest]
}.

shell {players on PostgresqlConnection $database} (Result of (List of Player) or PostgresqlProblem) {
  read Player rows of (players from 10) from database
}.
```

To connect, first describe your server with `access to "shop" as "app" at "db.example.com"`. To add a password or other options, use `access
with [$password ..., $limit ...]`. You can make the password with `PostgresqlPassword of text`, from `login.espuki`. Passwords are never shown
in error reports.

Then use `with postgresql access for T run {_ → database. ...}`. Your block runs with an open connection, which is always closed at the end,
even after an exception or if the block is cancelled.

| Function | Use it to |
|---|---|
| `read T rows of statement from database` | get the rows of a query, each one as a struct `T` |
| `execute statement on database` | run a statement and get the number of rows that changed |
| `transaction on database for T run {_ → work. ...}` | run several statements in a transaction |
| `message of problem` | get a description of a problem in one line |

You will always get a `Result of T or PostgresqlProblem`: either `$succeeded` with the value, or `$failed` with the problem.

## Connection pools

| Function | Use it for |
|---|---|
| `with postgresql pool of 10 connections to access for T run {_ → pool. ...}` | a pool that is closed at the end of the block |
| `lasting postgresql pool of 10 connections to access` | a pool that stays open until the program ends. Use this one in servers |
| `on pool for T run {_ → database. ...}` | running a block with a connection from the pool |

A pool can be shared between async blocks. When all the connections are in use, the next block has to wait. After 30 seconds, you will get the
problem `$busy`. To change this limit, use `pool of 10 connections and wait limit 5000 to access`, in milliseconds.

There is nothing left over from the previous block in a connection: no open transactions, temporary tables or changed settings. After an error
in a connection, a new one is opened.

If you use the pool of `with postgresql pool` after its block, you will get a compile error. This is why servers need a lasting pool: their
async blocks are still running when the block that started them is finished.

## Building queries

You don't have to write the SQL yourself. With `import "postgresql:queries.espuki".`, you can build a query from functions:

```text
core {people} (Table of Person) {table "people" of Person}.

core {adults in U8String $city from Integer $minimumAge} (Query on Person giving (fields [$id, $name] of Person)) {
  all of (people); where {((_ $age) at least minimumAge) and ((_ $city) is city)}; ordered by $name; first 10 rows; select [$id, $name]
}.
```

Run it with `rows of (adults in "Quito" from 18) from database`. You will get only the two fields that you selected. If you use a column that
isn't in the struct, or compare `$age` with a text, you will get a compile error. A query is a normal value, and you can decide in a
function which conditions to add.

| Function | SQL |
|---|---|
| `query where {condition}` | `where`. If you use it several times, the conditions are joined with `and` |
| `is`, `is not`, `less than`, `at most`, `greater than`, `at least`, `and`, `or`, `not` | conditions |
| `ordered by $field`, `ordered down by $field` | `order by` |
| `first 10 rows`, `after 20 rows` | `limit`, `offset` |
| `select [$id, $name]` | the columns |
| `insertion of rows in table` | `insert` |
| `change of [$age 31] in table where {condition}` | `update` |
| `removal from table where {condition}` | `delete` |

Use the last three with `execute`. For joins, groups and everything else, write the SQL with `statement "..."`.

To find out whether your struct still matches the table in the database, use `compare (people) with database`, for example when your program
starts. If a column is missing, has another type, or can be null when your field isn't optional, you will get a problem with all the
differences. Extra columns in the table are fine. For views, there is no way to know which columns can be null, and this isn't checked.

## Working with many rows

For large amounts of data, use `import "postgresql:bulk.espuki".`:

| Function | Use it to |
|---|---|
| `copy rows into table on database` | insert a list of rows with `copy`, which is faster than `insertion of _ in _` |
| `copy into table on database each {_ → count. ...}` | insert rows that don't fit in memory. Your block is called for more rows until there are none left |
| `read query from database in parts of 1000 each {_ → part. ...}` | read a large result in parts |

If a `copy` fails, none of its rows are added.

## Migrations

With `import "postgresql:migrations.espuki".`, you can keep the tables of your database up to date. Write a list of migrations:

```text
core {shop migrations} (List of Migration) {[
  migration "people" of [statement "create table people (id bigint primary key, name text not null)"],
  migration "ages" of [statement "alter table people add column age bigint"]
]}.
```

Then run `migrate database with migrations`. Any new migrations are applied, and you get how many there were. Each one runs in its own
transaction, and is recorded in the table `espuki_migrations`. If several programs do this at the same time, they take turns.

Don't change a migration after it has run. You will get a problem if you do, or if the database was already updated by a newer version of your
program.

### Migrations outside a transaction

Some statements can't run in a transaction. Write each of them as its own migration:

```text
migration "names" outside a transaction of (statement "create index concurrently names on people (name)")
```

If the program or the connection fails in the middle of one of these, there is no way to know whether it worked. No more migrations will run
until you have looked at the database and corrected the record. The message of the problem explains how.

If the server refused the statement, you can just run it again. After a failed `concurrently`, drop the invalid index first.

For a statement that takes more than 3 minutes, use a longer limit: `migrate (database limited to 3_600_000 milliseconds) with migrations`.

## Types

| PostgreSQL | Espuki |
|---|---|
| `boolean` | `Boolean` |
| `smallint`, `integer`, `bigint` | `Integer`, `NaturalNumber`, a bounded integer or `LargeInteger` |
| `real`, `double precision` | `Float64` |
| `numeric` | `Decimal places` from the module "decimal", or `LargeInteger` for whole numbers |
| any type, as text | `U8String` |

Column names are converted to camelCase: `created_at` is the field `$createdAt`. Use an optional type for columns that can be null. If a column
is missing, there is one too many, or a value doesn't fit in its field, you will get a problem with the names of the columns.

The text of a statement is always part of your code, and values are sent separately. This makes SQL injection impossible. If you forget the
value of a `$name`, or give one that isn't in the text, you will get a compile error. The same happens if you use a connection outside its
block, or in two async blocks at once.

## Handling problems

For errors from the server, you get all the details: the code (SQLSTATE), the message, the detail, the hint, the position in the statement,
the table, the column, the constraint and so on. Some of them can include data from your database. Those aren't part of `message of problem`,
and you can decide whether to log them.

Statements are cancelled after 3 minutes, or after the `$limit` of the access. For a single statement, use `execute statement on (database
limited to 10_000 milliseconds)`. If there is still no response 5 seconds later, the connection is closed and you get `$late`.

If a statement in a transaction fails and you continue anyway, everything is undone at the end, and the result is `$rolledBack`.

To retry an operation with the module "retry" of the standard library, check `problem is temporary` first. It's only true when there is no
risk of doing something twice.

## Security

Connections are encrypted with TLS 1.3, TLS_AES_256_GCM_SHA384 and ML-KEM-1024 keys. This isn't the default in PostgreSQL. You will need version
18 or later with OpenSSL 3.5 or later, and this line in `postgresql.conf`: `ssl_groups = 'MLKEM1024'`. With an older version, you will get a
problem that explains what is missing.

The certificate of the server must be valid for its host and signed by an authority that your system trusts. For another authority, use
`$certificates` with its file. Nothing is sent before this check, not even the name of the user.

Passwords are checked with SCRAM-SHA-256, and are never sent to the server. The server also has to prove that it knows the password. Older login
methods aren't supported.

There are two options for servers without ML-KEM-1024:

* If the server isn't yours, you can also accept weaker keys, with `["MLKEM1024", "X25519MLKEM768"]` in `$groups`.
* To turn off encryption, use `access with [$encryption (PostgresqlEncryption [$none (nothing)])]`. Anybody on the network can then read and
  change your data. Only do this on your own computer or in a private network.

Encryption only works in native programs. Use `espuki build`, and not `espuki run`.

## What's missing

* joins and groups in the query functions
* `copy ... to stdout`. For large results, use `read query from database in parts of N each {...}`
* channel binding, to tie a login to the certificate of the server
* types for arrays, dates and enums. You can read and write them as text

## Development

To run the tests, you will need a PostgreSQL server with the user `postgres` and the password `only-for-tests`:

```sh
tests/run.sh <espuki> <IP address>
```

They only create temporary tables. The output is compared with the files in `tests/expected`.

## License

BSD 2-Clause. See [LICENSE](LICENSE).
