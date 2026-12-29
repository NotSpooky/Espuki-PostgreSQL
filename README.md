# PostgreSQL for Espuki

With this library, Espuki programs can connect to PostgreSQL. The protocol of the server is implemented in Espuki, on top of the
basic operations of the language for connections, so you do not need `libpq` or any other library.

It works with PostgreSQL 10 and later, the versions with the login SCRAM-SHA-256. We ran the tests with 17.12 and 18.7.

## Use

Copy the library into a project with `espuki library add <folder> postgresql <address of this repository> <commit>`. Then import
it:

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

`with postgresql access for T run {_ → database. ...}` connects, runs the block with the connection and closes it, also when the
block throws or something cancels it. `access to "shop" as "app" at "db.example.com"` makes the access, and `access with
[$password ..., $limit ...]` changes it. The password is a `PostgresqlPassword` of `login.espuki`, made with `PostgresqlPassword
of text`, and never appears in failure reports.

| Operation | What it gives |
|---|---|
| `read T rows of statement from database` | the rows, each one as a struct `T` |
| `execute statement on database` | how many rows changed |
| `transaction on database for T run {_ → work. ...}` | what the block gives, after `commit` |
| `with postgresql pool of 10 connections to access for T run {_ → pool. ...}` | what the block gives, after every connection closed |
| `lasting postgresql pool of 10 connections to access` | a pool that stays until the program ends |
| `on pool for T run {_ → database. ...}` | what the block gives, with a connection that nobody else uses meanwhile |
| `message of problem` | a problem in one line |

Each operation gives a `Result of T or PostgresqlProblem`, which is `$succeeded` with its value or `$failed` with the problem.
Your program has to handle both.

Async blocks can share a pool. If every connection is in use, a block waits, and gets the problem `$busy` after 30 seconds. To
set another limit in milliseconds, use `pool of 10 connections and wait limit 5000 to access`. Each block gets a clean session,
without an open transaction, temporary tables or changed settings. Connections that failed are not used again.

The compiler checks that nothing uses the pool of `with postgresql pool` after its block. In a server, async blocks go on after
the ones that started them, so use `lasting postgresql pool` there. Its connections end with the program.

## Queries made with functions

`import "postgresql:queries.espuki".` adds functions that build statements for a table whose rows are a struct type:

```text
core {people} (Table of Person) {table "people" of Person}.

core {adults in U8String $city from Integer $minimumAge} (Query on Person giving (fields [$id, $name] of Person)) {
  all of (people); where {((_ $age) at least minimumAge) and ((_ $city) is city)}; ordered by $name; first 10 rows; select [$id, $name]
}.
```

`rows of (adults in "Quito" from 18) from database` gives the rows with the two selected fields. The compiler knows the type of
each column, so a comparison of `$age` with a text, or a column that the table does not have, does not compile. The parts of a
query are ordinary values, so a function can add a condition only when you need it.

| Function | SQL |
|---|---|
| `query where {condition}` | `where`, joined with `and` when there are several |
| `is`, `is not`, `less than`, `at most`, `greater than`, `at least`, `and`, `or`, `not` | the conditions |
| `ordered by $field`, `ordered down by $field` | `order by` |
| `first 10 rows`, `after 20 rows` | `limit`, `offset` |
| `select [$id, $name]` | the columns |
| `insertion of rows in table` | `insert` |
| `change of [$age 31] in table where {condition}` | `update` |
| `removal from table where {condition}` | `delete` |

The last three give statements for `execute`. For joins, groups and the rest of SQL, use `statement "..."`.

`compare (people) with database` checks that the table in the database has a column for each field, with a type that the field
can hold, and that a column that can be null has an optional field. Otherwise you get a problem with every difference. You can
do it when your program starts. The table can have more columns than the type. For a view, the server does not know which
columns can be null, so the comparison does not check that.

## Many rows

`import "postgresql:bulk.espuki".` adds operations that send and read many rows:

| Operation | What it gives |
|---|---|
| `copy rows into table on database` | adds the rows of a list with one `copy`, faster than `insertion of _ in _` |
| `copy into table on database each {_ → count. ...}` | asks the block for the next rows until it gives none, so they do not have to fit in memory |
| `read query from database in parts of 1000 each {_ → part. ...}` | runs the block with each part of the rows |

A `copy` adds all the rows or none.

## Migrations and retries

`import "postgresql:migrations.espuki".` adds `migrate database with migrations`, which applies the changes of a list that the database
does not have and gives how many it applied:

```text
core {shop migrations} (List of Migration) {[
  migration "people" of [statement "create table people (id bigint primary key, name text not null)"],
  migration "ages" of [statement "alter table people add column age bigint"]
]}.
```

Each one runs in a transaction with its record in the table `espuki_migrations`. A lock of the server lets one program migrate at a
time. A migration that ran and changed later is a problem, and so is a database that a newer program changed.

Some statements cannot run in a transaction. Write each of them as its own migration:

```text
migration "names" outside a transaction of (statement "create index concurrently names on people (name)")
```

Its record is marked as started, and later as complete. If the program or the connection ends in between, there is no way to
know what the server did. Other programs then refuse to migrate until you look at the database and correct the record, as the
problem explains. If the server refuses the statement, the migration can run again. If `concurrently` could not finish an index,
the index stays as an invalid one, so drop it first. For a statement that takes longer than the 3 minutes of a connection, raise
the limit: `migrate (database limited to 3_600_000 milliseconds) with migrations`.

With the module "retry" of the standard library, use `problem is temporary` to know whether repeating can help without doing
anything twice.

## What the compiler checks

- The text of a statement is a constant of the program. Data can only be one of its values, which are sent apart from the text,
  so nobody can change a statement through data.
- Each `$name` in the text has a value, and each value has its `$name`.
- The connection does not leave its block, and two async blocks cannot use it at the same time.

While the program runs, each column must fit the type of its field. A null only fits an optional type, and a missing or
extra column is a problem that names the columns.

| PostgreSQL | Espuki |
|---|---|
| `boolean` | `Boolean` |
| `smallint`, `integer`, `bigint` | `Integer`, `NaturalNumber`, a bounded integer or `LargeInteger` |
| `real`, `double precision` | `Float64` |
| `numeric` | `Decimal places` of the module "decimal", or `LargeInteger` for whole numbers |
| any type, as text | `U8String` |

The column of `$createdAt` is `created_at`.

## Problems

A problem of the server has every field that it sent: the code (SQLSTATE), the message, the detail, the hint, the place in the
statement, the table, the column, the constraint and the rest. The fields that can quote data of the database are left out of
`message of problem`, so you choose whether to print them.

The server stops a statement after 3 minutes, or after the `$limit` of the access. To give one statement another limit, use
`execute statement on (database limited to 10_000 milliseconds)`. If no answer comes 5 seconds after that, the program closes
the connection and gives `$late`.

When a statement of a transaction fails and the program goes on, the server undoes the whole transaction at the end. The result is
then `$rolledBack`, and never a success.

## Security

- With a password, the server must ask for it by SCRAM-SHA-256 and prove that it knows it too. The library never sends the
  password, and refuses the older logins, which protect it less.
- The connection is encrypted, and the certificate of the server must be for the name of the host. The system must trust the
  authority that signed it, or `$certificates` gives a file with the authority. The program sends nothing of its own,
  not even the user, before that.
- The encryption is TLS 1.3 with TLS_AES_256_GCM_SHA384 and keys from ML-KEM-1024. No server accepts these keys with its default
  settings: you need PostgreSQL 18 or newer, OpenSSL 3.5 or newer, and `ssl_groups = 'MLKEM1024'` in `postgresql.conf`. Older
  versions can only choose one elliptic curve, and then you get a problem that explains what is missing.
- `$groups` names the groups that the program accepts. `["MLKEM1024", "X25519MLKEM768"]` is for a server of others that does not have
  ML-KEM-1024, and its keys are weaker. The program checks the group before the login.
- `access with [$encryption (PostgresqlEncryption [$none (nothing)])]` turns all of this off. Others on the network can
  then read and change the statements and the rows, so use it only for a server on the same machine or on a network of your own.
- Only native programs (`espuki build`) can encrypt. `espuki run` gives a problem instead.

## Tests

`tests/run.sh <espuki> <IP address>` builds the tests and compares what they print with `tests/expected`. You need a test server
whose user `postgres` has the password `only-for-tests`. The tests only make temporary tables.

## Missing features

- Joins and groups in the queries made with functions.
- `copy ... to stdout`. `read query from database in parts of N each {...}` reads large results.
- The binding of a login to the certificate of the server.
- Types for arrays, dates and enums, which a program reads and writes as text.
